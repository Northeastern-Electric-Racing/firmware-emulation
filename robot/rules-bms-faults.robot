*** Settings ***
Documentation     AMS faults (EV2.11): what shepherd-3 must open the shutdown circuit for.
...               Real firmware and emulated sensors only, no stub.
...               Cell and temperature faults: rules-bms-cells.robot, rules-bms-temperature.robot.
Resource          bms.resource
Test Tags         board:shepherd-3

*** Test Cases ***
Healthy BMS Releases The Fault Output
    [Documentation]    With nothing wrong the AMS must let the shutdown circuit close, or the car never runs.
    [Tags]    rule:EV7.1.1
    Start BMS
    Run For    5
    Known Gap    shepherd-3 boots with PG15 low and only raises it on leaving Faulted
    ...    Pin Should Be    fault    high    EV7.1.1

Healthy Pack Does Not Trip
    [Tags]    rule:EV2.11.2
    Start BMS With Fault Pin Released
    ${start}=    Now
    Run For    10
    ${edges}=    Pin Edges    fault    ${start}
    Should Be Empty    ${edges}    msg=RULE EV2.11.2: BMS faulted on a healthy pack

Lost HV Plate Trips
    [Documentation]    Both isoSPI lines to the pack monitor broken.
    [Tags]    rule:EV2.11.2
    Start BMS With Fault Pin Released
    Execute Command    sysbus.spi3.hvA BreakLine "A"
    Execute Command    sysbus.spi3.hvA BreakLine "B"
    BMS Should Trip    15    EV2.11.2

Hung BMS Is Reset By Its Watchdog
    [Documentation]    1 s watchdog.
    [Tags]    rule:EV2.11.9
    Start BMS
    Hung Firmware Should Reset Within    1.5    EV2.11.9

BMS Reports Its Fault State
    [Documentation]    Lightning needs BmsCriticallyFaulted (0x1E, extended) to show AMS faults.
    [Tags]    rule:EV9.1.7
    Start BMS
    Known Gap    shepherd-3 never sends BmsCriticallyFaulted
    ...    BMS Should Send    0x1E    true    EV9.1.7

BMS Reports Precharge State
    [Documentation]    The VCU holds torque at zero until PrechargeStatus (0x601) says the TS is energized.
    [Tags]    rule:EV7.8.2
    Start BMS
    Known Gap    shepherd-3 never sends PrechargeStatus, so the VCU can never leave ready
    ...    BMS Should Send    0x601    false    EV7.8.2

*** Keywords ***
BMS Should Send
    [Arguments]    ${id}    ${extended}    ${rule}
    Run For    5
    # The shutdown status proves the BMS is on the bus and the probe hears it.
    ${alive}=    Frames    0x95    0
    Should Not Be Empty    ${alive}    msg=no traffic from the BMS at all
    ${frames}=    Frames    ${id}    0    ${extended}
    IF    not $frames    Fail    RULE ${rule}: the BMS sent no ${id} in 8 s
