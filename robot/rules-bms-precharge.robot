*** Settings ***
Documentation     Precharge and AIR rules (EV2.8, EV2.10) on shepherd-3. Real firmware and emulated HV plate
...               only, no stub. The firmware averages 5 samples and waits 200 ms, so each step runs 2 s.
Resource          bms.resource
Test Setup        Start BMS
Test Tags         board:shepherd-3

*** Test Cases ***
Second AIR Stays Open Below 90 Percent
    [Tags]    rule:EV2.10.1
    Close Shutdown Circuit
    ${volts}=    Evaluate    0.88 * ${PACK}
    TS Voltage    ${volts}
    Run For    3
    Second AIR Should Be    open    EV2.10.1    at 88 % of pack voltage

Second AIR Closes After Precharge
    [Tags]    rule:EV2.10.1
    Close Shutdown Circuit
    TS Voltage    100
    Run For    2
    Second AIR Should Be    open    EV2.10.1    at 100 V
    ${volts}=    Evaluate    0.95 * ${PACK}
    TS Voltage    ${volts}
    Run For    2
    Second AIR Should Be    closed    EV2.10.1    at 95 % of pack voltage

No Precharge With Shutdown Open
    [Tags]    rule:EV2.10.1
    TS Voltage    ${PACK}
    Run For    3
    Second AIR Should Be    open    EV2.10.1    while the shutdown circuit is open

Any Open Shutdown Tap Blocks Precharge
    [Tags]    rule:EV2.10.1
    TS Voltage    ${PACK}
    FOR    ${port}    ${pin}    IN    gpioC    0    gpioC    3    gpioB    0    gpioB    1
        Close Shutdown Circuit
        Run For    1
        Second AIR Should Be    closed    EV2.10.1    with every tap closed
        Execute Command    sysbus.${port} OnGPIO ${pin} false
        Run For    1
        Second AIR Should Be    open    EV2.10.1    with ${port} pin ${pin} open
    END

Opening Shutdown Opens The Second AIR
    [Tags]    rule:EV2.10.1    rule:EV2.8.2
    Close Shutdown Circuit
    TS Voltage    ${PACK}
    Run For    2
    Second AIR Should Be    closed    EV2.10.1    after precharge
    Open Shutdown Circuit
    Run For    1
    Second AIR Should Be    open    EV2.8.2    1 s after shutdown opened

Repeated TSMS Toggling Precharges Every Time
    [Documentation]    Each cycle the TS has discharged, so each must wait for precharge again.
    [Tags]    rule:EV2.10.2
    FOR    ${cycle}    IN RANGE    1    6
        TS Voltage    0
        Close Shutdown Circuit
        Run For    1
        Second AIR Should Be    open    EV2.10.2    before precharge in cycle ${cycle}
        TS Voltage    ${PACK}
        Run For    1
        Second AIR Should Be    closed    EV2.10.2    after precharge in cycle ${cycle}
        Open Shutdown Circuit
        Run For    1
        Second AIR Should Be    open    EV2.10.2    after shutdown in cycle ${cycle}
    END

Welded AIR Trips
    [Documentation]    TS still at pack voltage more than 5 s after shutdown opens.
    [Tags]    rule:EV2.8.3
    TS Voltage    470
    Run For    7
    TS Voltage    0
    Run For    2
    # The pin is high now (see Start BMS With Fault Pin Released), so a trip shows.
    Close Shutdown Circuit
    TS Voltage    ${PACK}
    Run For    2
    Second AIR Should Be    closed    EV2.10.1    after precharge
    Open Shutdown Circuit
    BMS Should Trip    7    EV2.8.3
