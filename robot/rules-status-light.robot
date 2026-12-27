*** Settings ***
Documentation     Tractive System Status Indicator (EV9.1.7) and lamp check (EV9.3) on lightning. These check
...               the red and green outputs of the firmware, not the lamps.
Resource          rules.resource
Test Tags         board:lightning

*** Variables ***
${IMD}              0x37
${BMS}              0x1E

*** Test Cases ***
Lamp Check At Power On
    [Documentation]    Both lights on together, starting within 1 s and lasting 2 to 3 s.
    [Tags]    rule:EV9.3.2
    Create Board    lightning
    Run For    5
    Known Gap    lightning keeps both lights off at boot (TODO in statemachine.rs)
    ...    Lamp Check Should Have Run

Green Is Steady Without Faults
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    ${start}=    Now
    Run For    5
    ${edges}=    Evaluate    []
    FOR    ${light}    IN    red    green
        ${e}=    Pin Edges    ${light}    ${start}
        IF    $e    Fail    RULE EV9.1.7: ${light} changed without a fault: ${e}
    END

BMS Fault Shows Red
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    Inject Every    100    ${BMS}    80    true
    Run For    0.5
    Light Should Show Fault    after a BMS fault

IMD Fault Shows Red
    [Documentation]    Every way the IMD reports an insulation fault or its own failure (EV7.9.4, EV9.1.7).
    [Tags]    rule:EV9.1.7    rule:EV7.9.4    stub
    [Template]    IMD Bit Should Show Red
    80    device error
    40    HV+ connection failure

IMD HV Minus Failure Shows Red
    [Tags]    rule:EV9.1.7    stub
    Known Gap    lightning ignores HV_neg_conn_fail
    ...    IMD Bit Should Show Red    20    HV- connection failure

IMD Earth Failure Shows Red
    [Tags]    rule:EV9.1.7    stub
    Known Gap    lightning ignores Earth_conn_fail
    ...    IMD Bit Should Show Red    10    earth connection failure

IMD Insulation Alarm Shows Red
    [Documentation]    The insulation fault itself.
    [Tags]    rule:EV9.1.7    stub
    Known Gap    lightning ignores Iso_alarm
    ...    IMD Bit Should Show Red    08    insulation alarm

Red Flashes At 2 To 5 Hz
    [Documentation]    50 % duty. If the lamp hardware does the flashing, delete this test.
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    Inject Every    100    ${BMS}    80    true
    Run For    0.5
    ${start}=    Now
    Run For    4
    Known Gap    lightning drives red steadily
    ...    Red Should Flash    ${start}

Reset Does Not Hide A Present Fault
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    Inject Every    100    ${BMS}    80    true
    Run For    0.5
    Inject    0x510    80
    Run For    0.5
    Light Should Show Fault    after a reset with the fault still present

Green Returns After Fault And Reset
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    Inject Every    100    ${BMS}    80    true
    Run For    0.5
    Inject Every    100    ${BMS}    00    true
    Run For    0.3
    Inject    0x510    80
    Run For    0.5
    Pin Should Be    green    high    EV9.1.7
    Pin Should Be    red    low    EV9.1.7

Silent BMS Is Not Shown As Healthy
    [Tags]    rule:EV9.1.7    rule:EV8.1.6    stub
    Start With No Faults
    Stop Injecting    ${BMS}    true
    Run For    10
    Known Gap    lightning has no timeout on the BMS
    ...    Pin Should Be    green    low    EV9.1.7

Silent IMD Is Not Shown As Healthy
    [Tags]    rule:EV9.1.7    stub
    Start With No Faults
    Stop Injecting    ${IMD}
    Run For    10
    Known Gap    lightning has no timeout on the IMD
    ...    Pin Should Be    green    low    EV9.1.7

Status Light Works With The Real BMS
    [Documentation]    The whole car with a healthy pack. Only the IMD is injected.
    [Tags]    rule:EV9.1.7    stub    board:shepherd-3
    Create Whole Car    lightning
    Inject Every    100    ${IMD}    00 00 00 00 00 00 00 00
    Run For    8
    Known Gap    lightning waits for BmsCriticallyFaulted, which shepherd-3 never sends
    ...    Pin Should Be    green    high    EV9.1.7

Hung Status Light Is Reset By Its Watchdog
    [Documentation]    5 s watchdog, so a hang cannot leave green on for good.
    [Tags]    rule:EV9.1.7
    Create Board    lightning
    Run For    2
    Hung Firmware Should Reset Within    6    EV9.1.7

*** Keywords ***
Start With No Faults
    [Documentation]    lightning ignores frames for its first 5 s.
    Create Board    lightning
    Inject Every    100    ${IMD}    00 00 00 00 00 00 00 00
    Inject Every    100    ${BMS}    00    true
    Run For    6
    Pin Should Be    green    high    EV9.1.7
    Pin Should Be    red    low    EV9.1.7

Light Should Show Fault
    [Arguments]    ${why}
    [Documentation]    Green off, red lit at some point in the next second (it may flash).
    ${start}=    Now
    ${red}=    Pin Is High    red
    Run For    1
    ${edges}=    Pin Edges    red    ${start}
    IF    not ${red} and not $edges    Fail    RULE EV9.1.7: red did not light ${why}
    ${green}=    Pin Is High    green
    IF    ${green}    Fail    RULE EV9.1.7: green still on ${why}

IMD Bit Should Show Red
    [Arguments]    ${flags}    ${what}
    Execute Command    Clear
    Start With No Faults
    Inject Every    100    ${IMD}    00 00 00 00 ${flags} 00 00 00
    Run For    0.5
    Light Should Show Fault    after IMD ${what}

Red Should Flash
    [Arguments]    ${since}
    ${edges}=    Pin Edges    red    ${since}
    ${rises}=    Evaluate    [t for t, l in $edges if l]
    IF    len($rises) < 3    Fail    RULE EV9.1.7: red does not flash (${edges})
    ${last}=    Set Variable    ${rises}[-1]
    ${span}=    Evaluate    $last - $rises[0]
    ${period}=    Evaluate    $span / (len($rises) - 1)
    ${on}=    Evaluate    sum(b[0] - a[0] for a, b in zip($edges, $edges[1:]) if a[1] and b[0] <= ${last})
    ${duty}=    Evaluate    $on / $span
    IF    not 200 <= ${period} <= 500 or not 0.45 <= ${duty} <= 0.55
        Fail    RULE EV9.1.7: red flashes every ${period} ms with duty ${duty}
    END

Lamp Check Should Have Run
    FOR    ${light}    IN    red    green
        ${edges}=    Pin Edges    ${light}    0
        ${ok}=    Evaluate
        ...    len($edges) >= 2 and $edges[0][1] == 1 and $edges[0][0] <= 1000 and 2000 <= $edges[1][0] - $edges[0][0] <= 3000
        IF    not ${ok}    Fail    RULE EV9.3.2: no lamp check on ${light} (edges ${edges})
    END
