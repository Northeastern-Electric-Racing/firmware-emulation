*** Settings ***
Documentation     cerberus-3 fault handling, driven through the whole car.
...               PG15 is the MCU fault output, active low: high = no fault, low = Faulted.
Resource          car.resource
Test Setup        Run Keywords    Start Car With Stub    AND    Create MCU Fault Pin Tester
Test Tags         req:bms-can-monitor    stub

*** Test Cases ***
Baseline Is Clean
    [Documentation]    With DCL arriving, no critical fault is active: PG15 high within 12 s of
    ...    boot and held 6 s (longer than the 5 s a fault stays active after its last trigger).
    Baseline Should Be Clean

BMS DCL Loss Pulls MCU Fault Pin Low
    [Documentation]    BMS monitor fires 4 s after the last DCL, state machine loop is 200 ms.
    Baseline Should Be Clean
    Stop BMS DCL
    MCU Fault Pin Should Go    low    5

MCU Fault Pin Recovers When DCL Resumes
    [Documentation]    A fault expires 5 s after its last trigger, plus the 200 ms loop.
    Baseline Should Be Clean
    Stop BMS DCL
    MCU Fault Pin Should Go    low    5
    Start BMS DCL
    MCU Fault Pin Should Go    high    6

*** Keywords ***
Baseline Should Be Clean
    ${ok}    ${err}=    Run Keyword And Ignore Error
    ...    Assert And Hold LED State    true    timeoutAssert=12    timeoutHold=6
    IF    '${ok}' != 'PASS'
        Fail    Baseline not clean: PG15 not high with DCL present; another critical fault is active (${err})
    END
