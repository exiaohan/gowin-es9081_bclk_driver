param([string]$ModelSim='D:\Program Files\Modelsim\win64')
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    if(!(Test-Path '.\restart_check')) { & "$ModelSim\vlib.exe" restart_check }
    $sources=@('..\src\audio_pll_stage.v','..\src\pll_init.v','..\src\es9081_tone.v','..\src\bclk_pll.v',
        '..\src\uart_tx.v','..\src\i2c_master.v','..\src\i2c_register.v','..\src\es9081_log.v','..\src\es9081_init.v',
        '..\src\es9081_bclk_only_top.v','..\tb\gowin_iobuf_sim.v','..\tb\es9081_model.v','..\tb\tb_snapshot_restart.v')
    & "$ModelSim\vlog.exe" -quiet -work restart_check $sources
    if($LASTEXITCODE -ne 0) { throw 'Snapshot recovery test compile failed' }
    & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin -l snapshot_restart_transcript -do 'run -all; quit -f' restart_check.tb_snapshot_restart gowin.GSR 2>&1 | Set-Content '.\snapshot_restart.log'
    if($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath '.\snapshot_restart.log' -Pattern 'RESULT: PASS' -Quiet)) {
        Get-Content '.\snapshot_restart.log';throw 'Snapshot recovery test failed'
    }
    Get-Content '.\snapshot_restart.log' | Select-String 'RESULT:|Errors:'
} finally { Pop-Location }
