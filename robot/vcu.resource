*** Comments ***
cerberus-3 (VCU) alone. The pedals are the emulated ADC. `Start Driveable VCU` also injects the traffic
the VCU needs from the BMS, lightning, inverter and steering wheel, so tests that use it are `stub`.

*** Settings ***
Resource            rules.resource

*** Variables ***
# APPS1, APPS2 ADC pin volts (sensor volts x 0.6). Travel is 2.1-3.4 V and 1.1-2.2 V at the sensor.
@{PEDAL_UP}         1.29    0.69
@{PEDAL_60}         1.728    1.056
# DriveLockStates (0x503), MSB first
&{LOCK_BITS}            BRAKE_OC=0x80    BRAKE_SC=0x40    ACCEL_OC=0x20    ACCEL_SC=0x10    ACCEL_DIFF=0x08

*** Keywords ***
Start VCU
    Create Board    cerberus-3
    Run For    2

Start Driveable VCU
    [Documentation]    Everything the VCU waits for is present, TS energized, no fault. Not in drive.
    Create Board    cerberus-3
    Inject Every    100    0x156    03 E8
    Inject Every    500    0xAAE    00 00 00 00    true
    Inject Every    100    0x416    00 00 00 00 00 00 01 E1
    BMS Reports    shutdown=closed    precharge=closed
    # Boot faults expire 5 s after their last trigger, and monitors run at 3-4 s.
    Run For    10
    Functional State Should Be    ready

BMS Reports
    [Arguments]    ${shutdown}=closed    ${precharge}=closed
    ${s}=    Set Variable If    '${shutdown}' == 'closed'    F8    00
    ${p}=    Set Variable If    '${precharge}' == 'closed'    02    00
    Inject Every    100    0x95    ${s}
    Inject Every    100    0x601    ${p}

Set Accelerator
    [Arguments]    ${apps1}    ${apps2}
    Execute Command    sysbus.adc2 SetChannelVoltage 12 ${apps1}
    Execute Command    sysbus.adc2 SetChannelVoltage 10 ${apps2}

Set Brake
    [Arguments]    ${state}
    [Documentation]    pressed = 18 %: above the 15 % "pressed" threshold, below the 20 % hard-brake one.
    ${volts}=    Set Variable If    '${state}' == 'pressed'    0.55    0.3
    Execute Command    sysbus.adc2 SetChannelVoltage 2 ${volts}
    Execute Command    sysbus.adc2 SetChannelVoltage 6 ${volts}

Press Button
    [Arguments]    ${id}
    Inject    0x680    ${id}
    Run For    0.1

Select Drive Mode
    [Arguments]    ${mode}
    [Documentation]    The driver's start action: brake, scroll the menu to ${mode}, Enter. Button numbers
    ...    are the ones cerberus-3 implements (6 = right, 7 = enter).
    ${clicks}=    Evaluate    ['pit', 'reverse', 'performance', 'efficiency'].index($mode) + 1
    Set Brake    pressed
    Run For    0.1
    FOR    ${_}    IN RANGE    ${clicks}
        Press Button    06
    END
    ${pressed_at}=    Now
    Press Button    07
    Functional State Should Be    ${mode}
    Set Brake    released
    Run For    0.1
    RETURN    ${pressed_at}

Functional State
    ${last}=    Probe    Last 0x501 false 0
    ${state}=    Evaluate
    ...    ['ready', 'pit', 'reverse', 'performance', 'efficiency', 'faulted'][bytes.fromhex($last)[5] >> 1 & 7]
    RETURN    ${state}

Functional State Should Be
    [Arguments]    ${want}
    ${got}=    Functional State
    Should Be Equal    ${got}    ${want}    msg=VCU state

Torque Commands
    [Arguments]    ${since}
    [Documentation]    AC current targets (A) sent to the inverter since ${since}. The VCU sends one every 10 ms.
    ${frames}=    Frames    0x36    ${since}
    ${amps}=    Evaluate    [int.from_bytes(d[:2], 'big', signed=True) / 10 for _, d in $frames]
    Should Not Be Empty    ${amps}    msg=no torque command from the VCU
    RETURN    ${amps}

Torque Should Be Zero
    [Arguments]    ${rule}    ${why}    ${for}=0.5
    ${start}=    Now
    Run For    ${for}
    ${amps}=    Torque Commands    ${start}
    ${worst}=    Evaluate    max($amps, key=abs)
    IF    ${worst} != 0    Fail    RULE ${rule}: inverter commanded ${worst} A ${why}

Torque Should Be Positive
    [Documentation]    Baseline: without this, a zero-torque check proves nothing.
    ${start}=    Now
    Run For    0.3
    ${amps}=    Torque Commands    ${start}
    Should Be True    $amps[-1] > 0    msg=car does not drive, so the test proves nothing

Drive With Pedal Down
    Start Driveable VCU
    Select Drive Mode    performance
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Positive
