*** Comments ***
Shared keywords for tests of the whole car (renode/car.resc: cerberus-3, shepherd-3, lightning in
one Renode, one CAN hub, one virtual clock). Timeouts are virtual (emulated) seconds.
Variables ${H5_ROOT} and ${RULES_ROOT} (absolute firmware workspace paths) come from robot/run.

*** Variables ***
${H5_ROOT}          ${CURDIR}/../h5-projects-rs
${RULES_ROOT}       ${CURDIR}/../RulesBoards
${CAR_RESC}         ${CURDIR}/../renode/car.resc

*** Keywords ***
Load Car
    [Documentation]    Creates the three machines without starting them.
    Execute Command    $h5root=@${H5_ROOT}
    Execute Command    $rulesroot=@${RULES_ROOT}
    Execute Command    include @${CAR_RESC}

Start Car
    Load Car
    Start Emulation

Select Board
    [Arguments]    ${name}
    Execute Command    mach set "${name}"

Create MCU Fault Pin Tester
    [Documentation]    cerberus-3 PG15 (active low). LED state True = high = no fault.
    Create LED Tester    sysbus.gpioG.mcuFaultPin    machine=cerberus-3    defaultTimeout=0

MCU Fault Pin Should Go
    [Arguments]    ${level}    ${within}
    [Documentation]    ${level}: high (no fault) or low (Faulted). ${within}: virtual seconds.
    ${state}=    Set Variable If    '${level}' == 'high'    true    false
    Run Keyword And Return If    '${level}' not in ('high', 'low')    Fail    level must be high or low, got ${level}
    ${ok}    ${err}=    Run Keyword And Ignore Error    Assert LED State    ${state}    timeout=${within}
    IF    '${ok}' != 'PASS'
        Fail    cerberus-3 MCU fault pin PG15 did not go ${level} within ${within} s (virtual): ${err}
    END
