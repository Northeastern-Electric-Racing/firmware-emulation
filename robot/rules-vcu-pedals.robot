*** Settings ***
Documentation     Accelerator signal rules (EV3.5.4, IC1.6). Sensor faults are confirmed for 95 ms and
...               pedals run every 10 ms, so a fault must be acted on within 0.2 s.
Resource          vcu.resource
Test Tags         board:cerberus-3

*** Test Cases ***
Sensor Faults Are Detected
    [Documentation]    Each of the faults EV3.5.4 names, on each sensor. 3.0 V at the pin is 5 V at the sensor:
    ...    a short to sensor power, and what the input's pull-up makes of an open circuit.
    [Tags]    rule:EV3.5.4    rule:EV3.5.6
    [Template]    Sensor Fault Should Set Lock
    # APPS1    APPS2    lock
    3.0        0.69     ACCEL_OC
    1.29       3.0      ACCEL_OC
    0          0.69     ACCEL_SC
    1.29       0        ACCEL_SC

Sensor Disagreement Is Detected
    [Documentation]    Both signals in range but 40 % apart.
    [Tags]    rule:IC1.6.4
    Sensor Fault Should Set Lock    1.60    0.69    ACCEL_DIFF

Healthy Pedal Sets No Lock
    [Tags]    rule:EV3.5.4
    Start VCU
    ${locks}=    Drive Locks
    Should Be Equal As Integers    ${locks & 0xF8}    0    msg=pedal lock set with healthy sensors

Sensor Fault Cuts Torque
    [Documentation]    Driving at 60 % pedal when one sensor fails.
    [Tags]    rule:EV3.5.4    rule:IC1.6.4    stub
    [Template]    Fault While Driving Should Cut Torque
    3.0      1.056
    1.728    3.0
    0        1.056
    1.728    0

Sensor Fault With Foot Off Gives No Torque
    [Documentation]    In drive with the pedal released, a sensor failing high must not move the car.
    [Tags]    rule:IC1.6.2    rule:IC1.6.4    stub
    Start Driveable VCU
    Select Drive Mode    performance
    ${start}=    Now
    Set Accelerator    3.0    0.69
    Run For    0.2
    ${amps}=    Torque Commands    ${start}
    ${peak}=    Evaluate    max($amps)
    Log    torque command peaked at ${peak} A before the fault was confirmed
    Torque Should Be Zero    IC1.6.4    with one sensor failed high and the pedal released

Torque Returns Only After Pedal Release
    [Documentation]    A fault that clears with the foot still down must not bring torque back.
    [Tags]    rule:IC1.6.2    stub
    Drive With Pedal Down
    Set Accelerator    3.0    1.056
    Run For    0.2
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Zero    IC1.6.2    after a sensor fault cleared with the pedal still down
    Set Accelerator    @{PEDAL_UP}
    Run For    0.2
    Set Accelerator    @{PEDAL_60}
    Torque Should Be Positive

Releasing The Pedal Stops Torque
    [Tags]    rule:IC1.6.2    rule:EV3.5.3    stub
    Drive With Pedal Down
    Set Accelerator    @{PEDAL_UP}
    Run For    0.1
    Torque Should Be Zero    IC1.6.2    with the pedal released

*** Keywords ***
Drive Locks
    ${last}=    Probe    Last 0x503 false 0
    ${locks}=    Evaluate    bytes.fromhex($last)[0]
    RETURN    ${locks}

Sensor Fault Should Set Lock
    [Arguments]    ${apps1}    ${apps2}    ${lock}
    Execute Command    Clear
    Start VCU
    Set Accelerator    ${apps1}    ${apps2}
    Run For    0.3
    ${locks}=    Drive Locks
    ${set}=    Evaluate    ${locks} & int($LOCK_BITS[$lock], 16)
    IF    not ${set}
        Fail    RULE EV3.5.4: APPS at ${apps1} / ${apps2} V did not set ${lock} (locks ${locks})
    END

Fault While Driving Should Cut Torque
    [Arguments]    ${apps1}    ${apps2}
    Execute Command    Clear
    Drive With Pedal Down
    Set Accelerator    ${apps1}    ${apps2}
    Run For    0.2
    Torque Should Be Zero    EV3.5.4    with APPS at ${apps1} / ${apps2} V
