@echo off
rem run_sim.bat - command-line xsim run of one testbench (does not touch the open Vivado project)
rem
rem Usage (double-click, or from cmd):   run_sim.bat tb_slave
rem Output (logs + waveform) goes to:    axil_regs\scripts\sim_out\
rem
rem If xvlog is not found, set VIVADO_BIN first, e.g.
rem    set VIVADO_BIN=C:\AMDDesignTools\2025.2\Vivado\bin

setlocal
set "TB=%~1"
if "%TB%"=="" set "TB=tb_slave"

set "SCRIPTS=%~dp0"
set "SRC=%SCRIPTS%..\axil_regs.srcs\sources_1\new"
set "SIM=%SCRIPTS%..\axil_regs.srcs\sim_1\new"
set "OUT=%SCRIPTS%sim_out"

set "VBIN=C:\AMDDesignTools\2025.2\Vivado\bin"
if defined VIVADO_BIN set "VBIN=%VIVADO_BIN%"
if defined VBIN set "PATH=%VBIN%;%PATH%"

where xvlog >nul 2>nul
if errorlevel 1 goto :noviv

if not exist "%OUT%" mkdir "%OUT%"
cd /d "%OUT%"

rem design files (skipped if they do not exist yet; top.v is not simulated, it holds VIO/ILA)
if exist "%SRC%\axil_slave_regs.v" call xvlog "%SRC%\axil_slave_regs.v"
if exist "%SRC%\axil_master.v"     call xvlog "%SRC%\axil_master.v"
if exist "%SRC%\test_sequencer.v"  call xvlog "%SRC%\test_sequencer.v"
if exist "%SRC%\uart_rx.v"            call xvlog "%SRC%\uart_rx.v"
if exist "%SRC%\uart_tx.v"            call xvlog "%SRC%\uart_tx.v"
if exist "%SRC%\cmd_bridge.v"         call xvlog "%SRC%\cmd_bridge.v"
if exist "%SRC%\seg7.v"               call xvlog "%SRC%\seg7.v"
if exist "%SRC%\axil_core.v"          call xvlog "%SRC%\axil_core.v"
call xvlog "%SIM%\%TB%.v"
if errorlevel 1 goto :fail

call xelab -debug typical -s %TB%_snap work.%TB%
if errorlevel 1 goto :fail

rem Tcl eats backslashes, so hand xsim the script path with forward slashes
set "TCLFILE=%SCRIPTS:\=/%xsim_run.tcl"
call xsim %TB%_snap -tclbatch "%TCLFILE%" -log %TB%_sim.log
echo.
echo ---- result (also in %OUT%\%TB%_sim.log) ----
findstr /C:"TB_" /C:"FAIL" "%OUT%\%TB%_sim.log"
echo Waveform: open %OUT%\%TB%_snap.wdb in Vivado (File - Open Waveform Database)
goto :end

:noviv
echo xvlog not found. Set VIVADO_BIN to your Vivado bin folder, e.g.
echo     set VIVADO_BIN=C:\AMD\2025.2\Vivado\bin
goto :end

:fail
echo Compile or elaborate FAILED - see the xvlog.log / xelab.log files in %OUT%

:end
if "%NOPAUSE%"=="" pause
endlocal
