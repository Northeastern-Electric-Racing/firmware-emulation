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

# ---- TEMPORARY: remove when shepherd-3 sends DCL (user decides when). See robot/README.md. ----
# Once shepherd sends DCL: drop Start Car With Stub, and make Stop/Start BMS DCL block / unblock
# only shepherd's 0x156 frames (not pause or unplug shepherd: that hides which fault fired).

Start Car With Stub
    [Documentation]    TEMPORARY. The whole car plus a stub sending the BMS DCL (0x156) that
    ...    shepherd-3 does not send yet, timed on cerberus-3's virtual clock.
    Load Car
    Execute Command    include @${CURDIR}/stub/CanStub.cs
    Select Board    cerberus-3
    Execute Command    machine CreateCanStub "canStub"
    Execute Command    connector Connect sysbus.canStub canHub
    Start BMS DCL
    Start Emulation

Start BMS DCL
    [Documentation]    TEMPORARY body: the stub sends DCL every 100 ms.
    Execute Command    sysbus.canStub SetPeriodic 0x156 false "E8 03" 100

Stop BMS DCL
    [Documentation]    TEMPORARY body: the stub stops sending DCL.
    Execute Command    sysbus.canStub StopPeriodic 0x156
