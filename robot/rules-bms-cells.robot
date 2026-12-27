*** Settings ***
Documentation     AMS cell sensing faults (EV2.11): what shepherd-3 must open the shutdown circuit for.
...               Real firmware and emulated sensors only, no stub. The firmware confirms a cell voltage or
...               die temperature fault for 30 s, so the limits here are 36 s: the rules give no number.
Resource          bms.resource
Test Tags         board:shepherd-3

*** Test Cases ***
Cell Overvoltage Trips
    [Documentation]    One cell, the last of the last chip, above the 4.2 V datasheet maximum. No restart:
    ...    also the sense-line demonstration of EV2.11.11.
    [Tags]    rule:EV2.11.4    rule:EV2.11.11    rule:EV10.4
    Start BMS With Fault Pin Released
    Cells    SetCellVoltage 9 13 4.3
    BMS Should Trip    36    EV2.11.4

Cell Undervoltage Trips
    [Documentation]    One cell below 2.5 V.
    [Tags]    rule:EV2.11.4    rule:EV2.11.11    rule:EV10.4
    Start BMS With Fault Pin Released
    Cells    SetCellVoltage 0 1 2.3
    BMS Should Trip    36    EV2.11.4

Lost Cell Monitor Trips
    [Documentation]    One monitor chip stops answering, so its 13 cells are unmonitored.
    [Tags]    rule:EV2.11.2    rule:EV2.11.4
    Start BMS With Fault Pin Released
    Cells    DisconnectChip 4
    BMS Should Trip    36    EV2.11.2

Open Cell Sense Wire Trips
    [Documentation]    Open wire checks run every 30 s and two in a row must fail.
    [Tags]    rule:EV2.11.2
    Start BMS With Fault Pin Released
    Cells    SetOpenWire 1 4 true
    BMS Should Trip    95    EV2.11.2
