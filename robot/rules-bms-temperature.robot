*** Settings ***
Documentation     AMS temperature faults (EV2.11): what shepherd-3 must open the shutdown circuit for.
...               Real firmware and emulated sensors only, no stub. The firmware confirms a cell voltage or
...               die temperature fault for 30 s, so the limits here are 36 s: the rules give no number.
Resource          bms.resource
Test Tags         board:shepherd-3

*** Test Cases ***
Cell Overtemperature Trips
    [Documentation]    Cells warm up 4 degC a second (less than the 5 degC step the firmware rejects) to 72 degC.
    [Tags]    rule:EV2.11.2    rule:EV2.11.11
    Start BMS With Fault Pin Released
    ${start}=    Now
    FOR    ${celsius}    IN RANGE    28    73    4
        Cells    SetAllThermistorTemperatures ${celsius}
        Run For    1
    END
    Known Gap    PackTooHot is never raised; readings above 60 degC are dropped as bad samples
    ...    Time Until Pin Goes    fault    low    ${start}    36    EV2.11.2

Lost Temperature Sensors Trip
    [Documentation]    The AMS must check the integrity of its temperature inputs: every thermistor of one
    ...    monitor chip shorted to ground.
    [Tags]    rule:EV2.11.2
    Start BMS With Fault Pin Released
    ${start}=    Now
    FOR    ${gpio}    IN RANGE    1    11
        Cells    SetGpioVoltage 3 ${gpio} 0
    END
    Known Gap    an invalid thermistor is ignored until reboot, with no fault
    ...    Time Until Pin Goes    fault    low    ${start}    36    EV2.11.2

Monitor Die Overtemperature Trips
    [Tags]    rule:EV2.11.2
    Start BMS With Fault Pin Released
    Cells    SetDieTemperature 2 75
    BMS Should Trip    36    EV2.11.2
