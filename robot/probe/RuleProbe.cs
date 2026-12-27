// Test instrument for the rule tests (robot/rules.resource): records every CAN frame on the hub and
// every edge of the watched LEDs with virtual timestamps, and can put frames on the bus.
// Recording changes nothing on the car. Injecting stands in for a device no emulated board
// provides: tests that do it are tagged `stub` (robot/README.md).
//
//   include @.../robot/probe/RuleProbe.cs
//   mach set "cerberus-3"
//   machine CreateRuleProbe "probe"
//   connector Connect sysbus.probe canHub
//   sysbus.probe WatchLed "rtds" sysbus.gpioD.rtdsPin
//
// Times are virtual milliseconds. Standard IDs are given and compared unshifted (0x36, not 0x36<<18).

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

using Antmicro.Renode.Core;
using Antmicro.Renode.Core.CAN;
using Antmicro.Renode.Core.Structure;
using Antmicro.Renode.Exceptions;
using Antmicro.Renode.Peripherals.CAN;
using Antmicro.Renode.Peripherals.Miscellaneous;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.CAN
{
    public static class RuleProbeExtensions
    {
        public static void CreateRuleProbe(this IMachine machine, string name)
        {
            // A machine peripheral (no bus address), so the CAN hub can find its machine.
            var probe = new RuleProbe(machine);
            machine.RegisterAsAChildOf(machine.SystemBus, probe, NullRegistrationPoint.Instance);
            machine.SetLocalName(probe, name);
        }
    }

    public class RuleProbe : ICAN
    {
        public RuleProbe(IMachine machine)
        {
            this.machine = machine;
        }

        // ---- time ----

        public string Now()
        {
            return Format(NowMs);
        }

        // ---- LEDs ----

        public void WatchLed(string name, LED led)
        {
            lock(sync)
            {
                edges[name] = new List<Tuple<double, bool>>();
                leds[name] = led;
            }
            led.StateChanged += (_, state) =>
            {
                lock(sync)
                {
                    edges[name].Add(Tuple.Create(NowMs, state));
                }
            };
        }

        // "t:1 t:0 ..." for every change after sinceMs; empty if the pin did not move.
        public string Edges(string name, double sinceMs)
        {
            lock(sync)
            {
                return String.Join(" ", GetEdges(name).Where(e => e.Item1 >= sinceMs)
                    .Select(e => Format(e.Item1) + ":" + (e.Item2 ? "1" : "0")));
            }
        }

        public bool Level(string name)
        {
            lock(sync)
            {
                GetEdges(name);
                return leds[name].State;
            }
        }

        // ---- frames seen ----

        public int Count(uint id, bool extended, double sinceMs)
        {
            return Matching(id, extended, sinceMs).Count;
        }

        // Data bytes of the newest frame as "AA BB ...", or "none".
        public string Last(uint id, bool extended, double sinceMs)
        {
            var found = Matching(id, extended, sinceMs);
            return found.Count == 0 ? "none" : String.Join(" ", found[found.Count - 1].Data.Select(b => b.ToString("X2")));
        }

        // Every frame as "t=AABB t=AABB ...", oldest first.
        public string Frames(uint id, bool extended, double sinceMs)
        {
            return String.Join(" ", Matching(id, extended, sinceMs)
                .Select(f => Format(f.Time) + "=" + String.Concat(f.Data.Select(b => b.ToString("X2")))));
        }

        // ---- injection ----

        public void Send(uint id, bool extended, string hexData)
        {
            Schedule(MakeFrame(id, extended, hexData), TimeInterval.Empty, () => true, null);
        }

        public void SetPeriodic(uint id, bool extended, string hexData, ulong periodMs)
        {
            if(periodMs == 0)
            {
                throw new RecoverableException("periodMs must be > 0");
            }
            ulong generation;
            lock(sync)
            {
                generation = ++generationCounter;
                periodic[Key(id, extended)] = generation;
            }
            // A newer schedule (or StopPeriodic) makes the pending send of this one a no-op.
            Schedule(MakeFrame(id, extended, hexData), TimeInterval.Empty,
                () => periodic.TryGetValue(Key(id, extended), out var current) && current == generation,
                TimeInterval.FromMilliseconds(periodMs));
        }

        public void StopPeriodic(uint id, bool extended)
        {
            lock(sync)
            {
                periodic.Remove(Key(id, extended));
            }
        }

        // ---- ICAN ----

        public void OnFrameReceived(CANMessageFrame message)
        {
            lock(sync)
            {
                frames.Add(new Seen
                {
                    Time = NowMs,
                    // Id is already unshifted for standard frames, unlike what CreateWithExtendedId takes.
                    Key = Key(message.Id, message.ExtendedFormat),
                    Data = message.Data.ToArray()
                });
            }
        }

        // The log outlives a machine reset (watchdog tests look across one).
        public void Reset()
        {
        }

        public event Action<CANMessageFrame> FrameSent;

        private void Schedule(CANMessageFrame frame, TimeInterval delay, Func<bool> stillWanted, TimeInterval? period)
        {
            machine.ScheduleAction(delay, _ =>
            {
                lock(sync)
                {
                    if(!stillWanted())
                    {
                        return;
                    }
                }
                FrameSent?.Invoke(frame);
                if(period.HasValue)
                {
                    Schedule(frame, period.Value, stillWanted, period);
                }
            });
        }

        private List<Seen> Matching(uint id, bool extended, double sinceMs)
        {
            var key = Key(id, extended);
            lock(sync)
            {
                return frames.Where(f => f.Key == key && f.Time >= sinceMs).ToList();
            }
        }

        private List<Tuple<double, bool>> GetEdges(string name)
        {
            if(!edges.TryGetValue(name, out var list))
            {
                throw new RecoverableException("LED '" + name + "' is not watched");
            }
            return list;
        }

        private static CANMessageFrame MakeFrame(uint id, bool extended, string hex)
        {
            var data = (hex ?? "").Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries)
                .Select(b => byte.Parse(b, NumberStyles.HexNumber, CultureInfo.InvariantCulture)).ToArray();
            if(data.Length > 8)
            {
                throw new RecoverableException("classic CAN data is at most 8 bytes");
            }
            return CANMessageFrame.CreateWithExtendedId(extended ? id : id << 18, data, extended, false, false, false);
        }

        private static ulong Key(uint id, bool extended)
        {
            return id | (extended ? 1UL << 32 : 0);
        }

        private static string Format(double ms)
        {
            return ms.ToString("F3", CultureInfo.InvariantCulture);
        }

        private double NowMs => machine.ElapsedVirtualTime.TimeElapsed.TotalMilliseconds;

        private readonly IMachine machine;
        private readonly object sync = new object();
        private readonly List<Seen> frames = new List<Seen>();
        private readonly Dictionary<string, List<Tuple<double, bool>>> edges = new Dictionary<string, List<Tuple<double, bool>>>();
        private readonly Dictionary<string, LED> leds = new Dictionary<string, LED>();
        private readonly Dictionary<ulong, ulong> periodic = new Dictionary<ulong, ulong>();
        private ulong generationCounter;

        private class Seen
        {
            public double Time;
            public ulong Key;
            public byte[] Data;
        }
    }
}
