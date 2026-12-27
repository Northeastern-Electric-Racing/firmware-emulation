*** Comments ***
shepherd-3 (BMS) alone. Its inputs are the emulated cell monitors, HV plate and shutdown sense pins.

*** Settings ***
Resource            rules.resource

*** Variables ***
${PACK}             481    # V: 130 cells at the model's default 3.7 V

*** Keywords ***
Start BMS
    Create Board    shepherd-3
    Run For    3

Start BMS With Fault Pin Released
    [Documentation]    shepherd-3 only drives its fault pin high when it leaves a fault, never on a healthy
    ...    boot (see `Healthy BMS Releases The Fault Output`). To make later trips visible, this makes one
    ...    fault and clears it: TS voltage up with the shutdown circuit open for more than 5 s reads as
    ...    welded AIRs, TS voltage back to 0 clears it.
    Start BMS
    TS Voltage    470
    Run For    7
    TS Voltage    0
    Run For    2
    ${high}=    Pin Is High    fault
    Should Be True    ${high}    msg=could not release the BMS fault pin, so no trip can be observed

TS Voltage
    [Arguments]    ${volts}
    Execute Command    sysbus.spi3.hvA TsVoltage ${volts}

Cells
    [Arguments]    ${command}
    Execute Command    sysbus.spi1.segA ${command}

Close Shutdown Circuit
    [Documentation]    All four sense taps high.
    Set Shutdown Taps    true

Open Shutdown Circuit
    Set Shutdown Taps    false

Set Shutdown Taps
    [Arguments]    ${closed}
    Execute Command    sysbus.gpioC OnGPIO 0 ${closed}
    Execute Command    sysbus.gpioC OnGPIO 3 ${closed}
    Execute Command    sysbus.gpioB OnGPIO 0 ${closed}
    Execute Command    sysbus.gpioB OnGPIO 1 ${closed}

BMS Should Trip
    [Arguments]    ${within}    ${rule}
    [Documentation]    The fault output goes low (opens the shutdown circuit) within ${within} s from now.
    ${start}=    Now
    ${seconds}=    Time Until Pin Goes    fault    low    ${start}    ${within}    ${rule}
    Log    tripped after ${seconds} s

Second AIR Closed
    [Documentation]    The precharge relay request as the HV plate chip holds it: GPO4 in CFGA byte 3,
    ...    bit 3, pulled low = energized.
    ${dump}=    Execute Command    sysbus.spi3.hvA Dump
    ${closed}=    Evaluate    not int(re.search(r'cfga=\\[(?:\\w\\w ){3}(\\w\\w)', $dump).group(1), 16) & 0x08    modules=re
    RETURN    ${closed}

Second AIR Should Be
    [Arguments]    ${state}    ${rule}    ${why}
    ${closed}=    Second AIR Closed
    ${want}=    Evaluate    $state == 'closed'
    IF    ${closed} != ${want}    Fail    RULE ${rule}: second AIR should be ${state} ${why}
