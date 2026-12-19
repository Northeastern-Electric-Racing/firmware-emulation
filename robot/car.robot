*** Settings ***
Documentation     The whole car loads in one Renode and each board runs its own firmware.
Resource          car.resource

*** Test Cases ***
All Boards Boot
    Load Car
    Execute Command    emulation RunFor "1"
    FOR    ${board}    IN    cerberus-3    shepherd-3    lightning
        Select Board    ${board}
        ${halted}=    Execute Command    sysbus.cpu IsHalted
        Should Contain    ${halted}    False    msg=${board} CPU is halted after 1 s
        ${pc}=    Execute Command    sysbus.cpu PC
        Should Not Be Equal As Integers    ${pc}    0    msg=${board} PC is 0
    END

Each Board Resets To Its Own Firmware
    Load Car
    Execute Command    emulation RunFor "1"
    FOR    ${board}    IN    cerberus-3    shepherd-3    lightning
        Select Board    ${board}
        ${before}=    Execute Command    sysbus GetSymbolAddress "main"
        Execute Command    machine Reset
        ${after}=    Execute Command    sysbus GetSymbolAddress "main"
        Should Be Equal    ${before}    ${after}    msg=${board} reloaded another board's ELF on reset
    END

MCU Fault Pin Is Observable
    [Documentation]    The state machine drives PG15 high at start; without DCL from a BMS it then
    ...    goes Faulted: PG15 low. Seeing both proves the observer follows the pin.
    Start Car
    Create MCU Fault Pin Tester
    MCU Fault Pin Should Go    high    3
    MCU Fault Pin Should Go    low    8
