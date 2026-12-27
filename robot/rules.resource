*** Comments ***
Shared keywords for the competition rule tests (robot/rules-*.robot, 2027 Formula Hybrid + Electric
rules). Time only advances in `Run For` (virtual seconds), so every test is deterministic.

Assertions about a rule fail with a message starting "RULE". `Known Gap` relies on that: it only
excuses a broken rule, never a broken test.

*** Settings ***
Library             String
Library             Collections
Resource            car.resource

*** Variables ***
${STRICT}           False    # robot/run -- --variable STRICT:True makes known gaps fail
${SPIN}             0x2009FF00    # top of SRAM3, above every board's stack

*** Keywords ***
# ---- machines ----

Create Board
    [Arguments]    ${board}
    [Documentation]    One board alone on the CAN hub, with the probe. Faster than the whole car.
    Execute Command    emulation CreateCANHub "canHub"
    Execute Command    emulation CreateSwitch "ethSwitch"
    ${root}=    Set Variable If    '${board}' == 'lightning'    ${RULES_ROOT}    ${H5_ROOT}
    Execute Command    $bin=@${root}/target/thumbv8m.main-none-eabihf/release/${board}
    Execute Command    include @${CURDIR}/../renode/${board}-board.resc
    Execute Command    include @${CURDIR}/probe/RuleProbe.cs
    Add Probe    ${board}

Create Whole Car
    [Documentation]    All three boards, with the probe on ${board}.
    [Arguments]    ${board}
    Load Car
    Execute Command    include @${CURDIR}/probe/RuleProbe.cs
    Add Probe    ${board}

Add Probe
    [Arguments]    ${board}
    Select Board    ${board}
    Execute Command    machine CreateRuleProbe "probe"
    Execute Command    connector Connect sysbus.probe canHub
    IF    '${board}' == 'lightning'
        Execute Command    sysbus.probe WatchLed "red" sysbus.gpioA.redLed
        Execute Command    sysbus.probe WatchLed "green" sysbus.gpioA.greenLed
    ELSE
        Execute Command    machine LoadPlatformDescription @${CURDIR}/probe/${board}-pins.repl
    END
    IF    '${board}' == 'cerberus-3'
        Execute Command    sysbus.probe WatchLed "rtds" sysbus.gpioD.rtdsPin
    END
    IF    '${board}' == 'shepherd-3'
        Execute Command    sysbus.probe WatchLed "fault" sysbus.gpioG.bmsFaultPin
    END

Run For
    [Arguments]    ${seconds}
    Execute Command    emulation RunFor "${seconds}"

# ---- probe ----

Probe
    [Arguments]    ${command}
    ${out}=    Execute Command    sysbus.probe ${command}
    ${out}=    Strip String    ${out}
    RETURN    ${out}

Now
    ${ms}=    Probe    Now
    ${ms}=    Convert To Number    ${ms}
    RETURN    ${ms}

Pin Is High
    [Arguments]    ${name}
    ${level}=    Probe    Level "${name}"
    ${high}=    Evaluate    $level == 'True'
    RETURN    ${high}

Pin Should Be
    [Arguments]    ${name}    ${level}    ${rule}
    ${high}=    Pin Is High    ${name}
    ${want}=    Evaluate    $level == 'high'
    IF    ${high} != ${want}    Fail    RULE ${rule}: ${name} should be ${level} and is not

Pin Edges
    [Arguments]    ${name}    ${since}
    [Documentation]    List of (time ms, level 0/1).
    ${raw}=    Probe    Edges "${name}" ${since}
    ${edges}=    Evaluate    [(float(e.split(':')[0]), int(e.split(':')[1])) for e in $raw.split()]
    RETURN    ${edges}

Time Until Pin Goes
    [Arguments]    ${name}    ${level}    ${since}    ${within}    ${rule}
    [Documentation]    Runs up to ${within} s more, then returns the seconds from ${since} (ms) to the
    ...    first edge to ${level}.
    ${bit}=    Evaluate    1 if $level == 'high' else 0
    ${step}=    Evaluate    min(1.0, float($within))
    ${steps}=    Evaluate    math.ceil(float($within) / $step)    modules=math
    FOR    ${_}    IN RANGE    ${steps}
        Run For    ${step}
        ${edges}=    Pin Edges    ${name}    ${since}
        ${hit}=    Evaluate    next((t for t, l in $edges if l == ${bit}), None)
        IF    $hit is not None    BREAK
    END
    IF    $hit is None    Fail    RULE ${rule}: ${name} did not go ${level} within ${within} s
    ${seconds}=    Evaluate    ($hit - $since) / 1000
    RETURN    ${seconds}

Frames
    [Arguments]    ${id}    ${since}    ${extended}=false
    [Documentation]    List of (time ms, bytes) for each frame of ${id} seen after ${since} ms.
    ${raw}=    Probe    Frames ${id} ${extended} ${since}
    ${frames}=    Evaluate    [(float(f.split('=')[0]), bytes.fromhex(f.split('=')[1])) for f in $raw.split()]
    RETURN    ${frames}

Inject
    [Arguments]    ${id}    ${data}    ${extended}=false
    Execute Command    sysbus.probe Send ${id} ${extended} "${data}"

Inject Every
    [Arguments]    ${ms}    ${id}    ${data}    ${extended}=false
    Execute Command    sysbus.probe SetPeriodic ${id} ${extended} "${data}" ${ms}

Stop Injecting
    [Arguments]    ${id}    ${extended}=false
    Execute Command    sysbus.probe StopPeriodic ${id} ${extended}

# ---- known gaps ----

Known Gap
    [Arguments]    ${reason}    ${keyword}    @{args}
    [Documentation]    Runs a rule assertion the firmware is known to break today. Broken: the test is
    ...    skipped with the reason (it fails with STRICT). Not broken any more: the test fails, so
    ...    this wrapper gets removed. Any failure that isn't a RULE failure is a real failure.
    Set Tags    known-gap
    ${status}    ${error}=    Run Keyword And Ignore Error    ${keyword}    @{args}
    IF    '${status}' == 'PASS'
        Fail    Known gap is closed: remove `Known Gap` from this test. It was: ${reason}
    END
    ${is_rule}=    Evaluate    str($error).startswith('RULE')
    IF    not ${is_rule} or ${STRICT}    Fail    ${error}
    Skip    KNOWN GAP: ${reason} | ${error}

# ---- watchdog ----

Hang Firmware
    [Documentation]    Traps the CPU in a one-instruction loop in RAM with interrupts masked, as a hung
    ...    firmware would be. Only the independent watchdog can end it.
    Execute Command    sysbus.cpu IsHalted true
    Execute Command    sysbus WriteDoubleWord ${SPIN} 0xE7FEE7FE
    Execute Command    sysbus.cpu PRIMASK 1
    Execute Command    sysbus.cpu PC ${SPIN}
    Execute Command    sysbus.cpu IsHalted false

Hung Firmware Should Reset Within
    [Arguments]    ${seconds}    ${rule}
    Hang Firmware
    Run For    0.1
    ${pc}=    Execute Command    sysbus.cpu PC
    Should Be Equal As Integers    ${pc}    ${SPIN}    msg=the hang did not take
    Run For    ${seconds}
    ${pc}=    Execute Command    sysbus.cpu PC
    ${stuck}=    Evaluate    int($pc.strip(), 16) & ~1 == int($SPIN, 16)
    IF    ${stuck}    Fail    RULE ${rule}: hung firmware was not reset within ${seconds} s
