*** Settings ***
Documentation     Start sequence, ready-to-drive sound, shutdown and loss of CAN on cerberus-3 (EV7.7, EV7.8,
...               EV9.4, EV8.1.6).
Resource          vcu.resource
Test Tags         board:cerberus-3

*** Test Cases ***
No Torque Or Sound Before Start
    [Documentation]    Boot with the pedal down and nothing else done.
    [Tags]    rule:EV7.7.2    rule:EV9.4.1
    Create Board    cerberus-3
    Set Accelerator    @{PEDAL_60}
    Run For    0.5
    Torque Should Be Zero    EV7.7.2    before any start action    for=3
    Horn Should Not Have Sounded    0    before any start action

Energized TS Alone Does Not Drive
    [Documentation]    Shutdown closed and precharged, but no driver action.
    [Tags]    rule:EV7.7.2    rule:EV9.4.1    stub
    Start Driveable VCU
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Zero    EV7.7.2    without a start action    for=1
    Horn Should Not Have Sounded    0    without a start action

Start Is Refused With Shutdown Open
    [Tags]    rule:EV7.7.1    rule:EV7.8.2    stub
    Start Driveable VCU
    BMS Reports    shutdown=open    precharge=open
    Run For    0.3
    Set Brake    pressed
    Press Button    06
    Press Button    07
    Functional State Should Be    ready
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Zero    EV7.7.1    with the shutdown circuit open

Ready To Drive Sound Lasts 1 To 3 Seconds
    [Documentation]    One unbroken sound when each forward mode becomes ready to drive, and only one.
    [Tags]    rule:EV9.4.1    stub
    [Template]    Entering Mode Should Sound The Horn Once
    pit
    performance
    efficiency

Ready To Drive Sound In Reverse
    [Documentation]    In reverse the motor also responds to the pedal, so the same rule applies.
    [Tags]    rule:EV9.4.1    stub
    Start Driveable VCU
    ${start}=    Select Drive Mode    reverse
    Run For    4
    Known Gap    reverse only plays repeating 0.5 s beeps
    ...    Horn Should Have Sounded Once    ${start}    reverse

Opening Shutdown Stops The Motor
    [Documentation]    And closing it again must not drive until the driver starts again (EV7.7.2, note to EV7.6.4).
    [Tags]    rule:EV7.7.2    rule:EV7.7.3    rule:EV7.6.4    rule:EV7.8.2    rule:EV3.5.8    stub
    Drive With Pedal Down
    BMS Reports    shutdown=open    precharge=open
    Run For    0.5
    Torque Should Be Zero    EV3.5.8    with the shutdown circuit open
    Functional State Should Be    ready
    BMS Reports    shutdown=closed    precharge=closed
    Run For    0.5
    Torque Should Be Zero    EV7.7.2    after shutdown closed again without a start action    for=1
    Set Accelerator    @{PEDAL_UP}
    Run For    0.2
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Zero    EV7.7.2    after a pedal cycle without a start action

Losing Precharge Stops The Motor
    [Tags]    rule:EV7.8.2    rule:EV3.5.8    stub
    Drive With Pedal Down
    BMS Reports    shutdown=closed    precharge=open
    Run For    0.5
    Torque Should Be Zero    EV7.8.2    without precharge
    Functional State Should Be    ready

Losing BMS CAN Stops The Motor
    [Documentation]    The BMS goes silent. The VCU's monitor runs at 4 s and its loop at 0.2 s. This covers
    ...    torque only: EV7.1.1(9) also wants an independent CAN watchdog relay, which is hardware.
    [Tags]    rule:EV8.1.6    rule:EV7.1.1    stub
    Drive With Pedal Down
    Stop Injecting    0x156
    Stop Injecting    0x95
    Stop Injecting    0x601
    Run For    4.5
    Torque Should Be Zero    EV8.1.6    after the BMS went silent
    Functional State Should Be    faulted

Losing All CAN Stops The Motor
    [Documentation]    The VCU hears nothing at all.
    [Tags]    rule:EV8.1.6    rule:EV7.1.1    stub
    Drive With Pedal Down
    Stop Injecting    0x156
    Stop Injecting    0x95
    Stop Injecting    0x601
    Stop Injecting    0x416
    Stop Injecting    0xAAE    true
    Run For    4.5
    Torque Should Be Zero    EV8.1.6    after all CAN traffic stopped

Hung VCU Is Reset By Its Watchdog
    [Documentation]    1 s watchdog, so a hang cannot hold a torque request for good.
    [Tags]    rule:IC1.6.2
    Start VCU
    Hung Firmware Should Reset Within    1.5    IC1.6.2

*** Keywords ***
Horn Should Not Have Sounded
    [Arguments]    ${since}    ${why}
    ${edges}=    Pin Edges    rtds    ${since}
    IF    $edges    Fail    RULE EV9.4.1: horn sounded ${why}

Horn Should Have Sounded Once
    [Arguments]    ${since}    ${mode}
    ${edges}=    Pin Edges    rtds    ${since}
    ${levels}=    Evaluate    [l for _, l in $edges]
    IF    $levels != [1, 0]    Fail    RULE EV9.4.1: entering ${mode} should give one sound, horn edges were ${edges}
    ${seconds}=    Evaluate    ($edges[1][0] - $edges[0][0]) / 1000
    IF    not 1 <= ${seconds} <= 3    Fail    RULE EV9.4.1: sound lasted ${seconds} s, must be 1 to 3 s

Entering Mode Should Sound The Horn Once
    [Arguments]    ${mode}
    Execute Command    Clear
    Start Driveable VCU
    ${start}=    Select Drive Mode    ${mode}
    Run For    4
    Horn Should Have Sounded Once    ${start}    ${mode}
