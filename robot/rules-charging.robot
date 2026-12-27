*** Settings ***
Documentation     Charging rules (EV12.2) on shepherd-3. The charger box is injected, so every test is `stub`.
Resource          bms.resource
Test Tags         board:shepherd-3    stub

*** Test Cases ***
BMS Charges Only With Shutdown Closed
    [Tags]    rule:EV12.2.14
    Start BMS
    Connect Charger
    Run For    3
    Charger Should Be    off    EV12.2.14    with the shutdown circuit open

Healthy Pack Charges
    [Documentation]    Baseline for the tests below: charging does start.
    [Tags]    rule:EV2.11.1
    Start Charging

Opening Shutdown Stops Charging
    [Documentation]    A shutdown button, or the IMD or AMS relay, opens the circuit.
    [Tags]    rule:EV12.2.15
    Start Charging
    Open Shutdown Circuit
    Run For    2
    Charger Should Be    off    EV12.2.15    2 s after the shutdown circuit opened

BMS Fault Stops Charging
    [Tags]    rule:EV12.2.15
    Start Charging
    Execute Command    sysbus.spi3.hvA BreakLine "A"
    Execute Command    sysbus.spi3.hvA BreakLine "B"
    Run For    15
    Charger Should Be    off    EV12.2.15    after an AMS fault

*** Keywords ***
Connect Charger
    [Documentation]    ChargerBoxStatus: 481.0 V, 0 A, no errors.
    Inject Every    500    0x18FF50E5    12 CA 00 00 00 00 00 00    true

Start Charging
    Start BMS
    Close Shutdown Circuit
    Run For    1
    Connect Charger
    Run For    3
    Charger Should Be    on    EV2.11.1    with a healthy pack

Charger Should Be
    [Arguments]    ${state}    ${rule}    ${why}
    [Documentation]    From the newest BmsChargeMessageSend: byte 4 is 0 to charge, 0xFF to stop.
    ${now}=    Now
    ${frames}=    Frames    0x1806E5F4    ${now - 1500}    true
    Should Not Be Empty    ${frames}    msg=no charger command in the last 1.5 s
    ${got}=    Evaluate    'on' if $frames[-1][1][4] == 0 else 'off'
    IF    $got != $state    Fail    RULE ${rule}: charger commanded ${got} ${why}
