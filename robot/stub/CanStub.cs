// TEMPORARY: remove when shepherd-3 sends DCL (user decides when).
//
// Sends periodic CAN frames into a CAN hub on one machine's virtual clock, standing in for
// traffic no emulated board sends yet (shepherd-3's DCL, MaxDcCurrentCommand 0x156). Only used by
// robot/car.resource (Start Car With Stub, Start/Stop BMS DCL); tests never call it directly.
//
//   include @.../robot/stub/CanStub.cs
//   mach set "cerberus-3"
//   machine CreateCanStub "canStub"
//   connector Connect sysbus.canStub canHub
//   sysbus.canStub SetPeriodic 0x156 false "E8 03" 100     # id, extended, data bytes (hex), period ms
//   sysbus.canStub StopPeriodic 0x156

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

using Antmicro.Renode.Core;
using Antmicro.Renode.Core.CAN;
using Antmicro.Renode.Core.Structure;
using Antmicro.Renode.Exceptions;
using Antmicro.Renode.Logging;
using Antmicro.Renode.Peripherals.CAN;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.CAN
{
    public static class CanStubExtensions
    {
        public static void CreateCanStub(this IMachine machine, string name)
        {
            // A machine peripheral (no bus address), so the CAN hub can find its machine.
            var stub = new CanStub(machine);
            machine.RegisterAsAChildOf(machine.SystemBus, stub, NullRegistrationPoint.Instance);
            machine.SetLocalName(stub, name);
        }
    }

    public class CanStub : ICAN
    {
        public CanStub(IMachine machine)
        {
            this.machine = machine;
        }

        public void SetPeriodic(uint id, bool extended, string hexData, ulong periodMs)
        {
            if(periodMs == 0)
            {
                throw new RecoverableException("periodMs must be > 0");
            }
            var data = ParseHex(hexData);
            if(data.Length > 8)
            {
                throw new RecoverableException("classic CAN data is at most 8 bytes");
            }
            lock(schedules)
            {
                // A new generation makes any pending send of the old schedule a no-op.
                var generation = ++generationCounter;
                schedules[id] = generation;
                // Standard IDs live in bits 18-28 of the identifier, as in STM32H5_FDCAN.cs.
                var frame = CANMessageFrame.CreateWithExtendedId(extended ? id : id << 18, data, extended, false, false, false);
                Send(id, generation, frame, TimeInterval.FromMilliseconds(periodMs), TimeInterval.Empty);
            }
        }

        public void StopPeriodic(uint id)
        {
            lock(schedules)
            {
                schedules.Remove(id);
            }
        }

        public void OnFrameReceived(CANMessageFrame message)
        {
            // The stub only sends.
        }

        public void Reset()
        {
            lock(schedules)
            {
                schedules.Clear();
            }
        }

        public event Action<CANMessageFrame> FrameSent;

        private void Send(uint id, ulong generation, CANMessageFrame frame, TimeInterval period, TimeInterval delay)
        {
            machine.ScheduleAction(delay, _ =>
            {
                lock(schedules)
                {
                    if(!schedules.TryGetValue(id, out var current) || current != generation)
                    {
                        return;
                    }
                }
                FrameSent?.Invoke(frame);
                Send(id, generation, frame, period, period);
            });
        }

        private static byte[] ParseHex(string hex)
        {
            return (hex ?? "").Split(new[] { ' ', ',', ':' }, StringSplitOptions.RemoveEmptyEntries)
                .Select(b => byte.Parse(b, NumberStyles.HexNumber, CultureInfo.InvariantCulture))
                .ToArray();
        }

        private readonly IMachine machine;
        private readonly Dictionary<uint, ulong> schedules = new Dictionary<uint, ulong>();
        private ulong generationCounter;
    }
}
