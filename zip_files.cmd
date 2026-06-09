@echo off
setlocal EnableDelayedExpansion

:: ============================================================
:: zip_inputs.cmd
::
:: Usage:
::   zip_inputs.cmd <output_dir> <pattern1> [pattern2] [...]
::
:: Example:
::   zip_inputs.cmd "C:\outputs" "C:\inputs\1\*.csv" "C:\inputs\2\*.abc"
::
:: Behaviour:
::   - Scans each input pattern for matching files
::   - Compresses each file individually into <output_dir>\<filename>.zip
::   - Deletes the source file only after a verified successful zip
::   - Skips files that are locked (being written by another process)
::   - Skips files that appear/disappear mid-run without error
::   - Overwrites existing zips of the same name in output dir
::   - Logs errors to a file next to this script; never aborts on error
:: ============================================================

:: --- Configuration ---
set "SEVENZIP=C:\Program Files\7-Zip\7z.exe"
set "LOG=%~dp0zip_inputs.log"

:: --- Argument validation ---
if "%~1"=="" goto :usage
if "%~2"=="" goto :usage

set "OUTPUT_DIR=%~1"

:: Ensure output directory exists
if not exist "%OUTPUT_DIR%\" (
    mkdir "%OUTPUT_DIR%" 2>nul
    if errorlevel 1 (
        call :log "FATAL: Cannot create output dir: %OUTPUT_DIR%"
        exit /b 1
    )
)

:: Verify 7-Zip is available
if not exist "%SEVENZIP%" (
    call :log "FATAL: 7-Zip not found at: %SEVENZIP%"
    exit /b 1
)

:: --- Process each input pattern (args 2 onwards) ---
:arg_loop
shift
if "%~1"=="" goto :done

set "PATTERN=%~1"

:: Split pattern into directory and filename mask
::   ~dp1 = drive+path of arg, but since we've shifted, use the variable
for %%P in ("%PATTERN%") do (
    set "INPUT_DIR=%%~dpP"
    set "FILE_MASK=%%~nxP"
)

:: Remove trailing backslash from dir (for clean display only)
set "INPUT_DIR_DISPLAY=!INPUT_DIR:~0,-1!"

:: Skip if input directory does not exist
if not exist "!INPUT_DIR!" (
    call :log "WARN: Input dir not found, skipping pattern: !PATTERN!"
    goto :arg_loop
)

call :log "INFO: Scanning !INPUT_DIR_DISPLAY! for !FILE_MASK!"

:: Snapshot matching files NOW into a temporary file.
:: Using a snapshot avoids acting on files added mid-loop.
set "TMPLIST=%TEMP%\zip_inputs_%RANDOM%.tmp"
dir /b /a-d "!INPUT_DIR!!FILE_MASK!" > "!TMPLIST!" 2>nul

:: Process each snapshotted filename
for /f "usebackq delims=" %%F in ("!TMPLIST!") do (
    set "SRCFILE=!INPUT_DIR!%%F"
    set "ZIPFILE=%OUTPUT_DIR%\%%F.zip"

    :: -- File may have been removed by external process since snapshot --
    if not exist "!SRCFILE!" (
        :: Silent skip — file gone before we touched it
        goto :next_file
    )

    :: -- Lock check: try to open the file exclusively --
    :: Redirect a null read; if the file is locked the open fails.
    2>nul (
        >> "!SRCFILE!" (call )
    )
    if errorlevel 1 (
        :: File is locked — skip silently, will retry on next scheduled run
        goto :next_file
    )

    :: -- Zip the file (overwrite existing zip with -y flag) --
    :: -tzip  : zip format
    :: -mx=5  : moderate compression
    :: -y     : assume yes on all prompts (overwrites)
    :: -bso0  : suppress standard output
    :: -bse0  : suppress error output (we check exit code instead)
    "%SEVENZIP%" a -tzip -mx=5 -y -bso0 -bse0 "!ZIPFILE!" "!SRCFILE!"
    set "ZIP_RC=!errorlevel!"

    if !ZIP_RC! neq 0 (
        call :log "ERROR: 7-Zip failed (rc=!ZIP_RC!) for: !SRCFILE!"
        goto :next_file
    )

    :: -- Verify the zip was actually written before deleting source --
    if not exist "!ZIPFILE!" (
        call :log "ERROR: Zip not found after 7-Zip reported success: !ZIPFILE!"
        goto :next_file
    )

    :: -- Delete source only after verified success --
    del /f /q "!SRCFILE!" 2>nul
    if errorlevel 1 (
        call :log "WARN: Zipped OK but could not delete source: !SRCFILE!"
    ) else (
        call :log "OK:   !SRCFILE! -> !ZIPFILE!"
    )

    :next_file
)

del /f /q "!TMPLIST!" 2>nul
goto :arg_loop

:done
exit /b 0

:: ============================================================
:: :log  —  Append a timestamped line to the log file
:: Usage: call :log "message"
:: ============================================================
:log
    set "_MSG=%~1"
    :: Build timestamp from environment variables (no external tools needed)
    set "_TS=%DATE% %TIME%"
    >> "%LOG%" echo [!_TS!] !_MSG!
    echo [!_TS!] !_MSG!
    exit /b 0

:usage
    echo Usage: %~nx0 ^<output_dir^> ^<pattern1^> [pattern2] [...]
    echo Example: %~nx0 "C:\outputs" "C:\inputs\1\*.csv" "C:\inputs\2\*.abc"
    exit /b 1
