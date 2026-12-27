param(
    [string]$ModelSim='D:\Program Files\Modelsim\win64',
    [string]$GowinSimLib='D:\Program Files\Gowin\Gowin_V1.9.12.04_x64\IDE\simlib\gw5a\prim_sim.v',
    [switch]$ClockOnly,
    [switch]$ReuseNativeClock
)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Push-Location $PSScriptRoot
try {
    if (!(Test-Path '.\work')) { & "$ModelSim\vlib.exe" work; if($LASTEXITCODE -ne 0) { throw 'vlib failed' } }
    if (!(Test-Path '.\gowin')) { & "$ModelSim\vlib.exe" gowin }
    & "$ModelSim\vlog.exe" -quiet -work gowin $GowinSimLib
    if($LASTEXITCODE -ne 0) { throw 'Gowin simulation library compile failed' }
    if (!(Test-Path '.\gowin_fast')) { & "$ModelSim\vlib.exe" gowin_fast }
    & "$ModelSim\vlog.exe" -quiet -work gowin_fast '..\tb\pll_fast_model.v'
    if($LASTEXITCODE -ne 0) { throw 'Fast integration PLL model compile failed' }
    $sources=@('..\src\audio_pll_stage.v','..\src\pll_init.v','..\src\es9081_tone.v','..\src\bclk_pll.v','..\src\uart_tx.v','..\src\i2c_master.v','..\src\i2c_register.v',
        '..\src\es9081_log.v','..\src\es9081_init.v','..\src\es9081_bclk_only_top.v',
        '..\tb\gowin_iobuf_sim.v','..\tb\es9081_model.v','..\tb\tb_bclk_only.v',
        '..\tb\tb_clock_reset.v','..\tb\tb_i2c_errors.v','..\tb\tb_tone_serial.v','..\tb\tb_fpga_wait.v','..\tb\tb_heartbeat_period.v')
    & "$ModelSim\vlog.exe" -quiet -work work $sources
    if($LASTEXITCODE -ne 0) { throw 'Verilog compile failed' }
    if($ClockOnly) {
        $checks=@(
            @{Log='tb_heartbeat_period'; Top='tb_heartbeat_period'; Lib='gowin'; Args=@()},
            @{Log='tb_clock_reset'; Top='tb_clock_reset'; Lib='gowin'; Args=@()},
            @{Log='tone_production'; Top='tb_bclk_only'; Lib='gowin_fast'; Args=@('-gPLAY_TONE=1','-gFAST=0')}
        )
        foreach($stage in 1..4) { $checks+=@{Log="fpga_wait_$stage"; Top='tb_fpga_wait'; Lib='gowin_fast'; Args=@("-gBLOCK_STAGE=$stage")} }
        foreach($check in $checks) {
            $log=Join-Path $PSScriptRoot ($check.Log+'.log')
            $checkArgs=$check.Args
            & "$ModelSim\vsim.exe" -c -L $check.Lib -L gowin @checkArgs -do 'run -all; quit -f' ('work.'+$check.Top) 'gowin.GSR' 2>&1 | Set-Content $log
            if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw ($check.Log+' failed') }
            Get-Content $log | Select-String 'RESULT:|Blocked stage=|Qualified all|fault='
        }
        Write-Host 'All 7 clock/reset checks passed.'
        return
    }
    foreach($fault in 0..6) {
        $log=Join-Path $PSScriptRoot "case_$fault.log"
        & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin "-gFAULT=$fault" -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
        if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw "case $fault failed" }
        Get-Content $log | Select-String 'RESULT:|fault='
    }
    $log=Join-Path $PSScriptRoot 'address_4a.log'
    & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin -gADDRESS=74 -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw 'address scan test failed' }
    Get-Content $log | Select-String 'RESULT:|fault='
    foreach($test in @('tb_clock_reset','tb_i2c_errors','tb_heartbeat_period')) {
        $log=Join-Path $PSScriptRoot "$test.log"
        if($test -eq 'tb_clock_reset' -and $ReuseNativeClock) {
            $binding=Get-Content (Join-Path $PSScriptRoot 'native_clock_binding.json') -Raw | ConvertFrom-Json
            foreach($entry in $binding) {
                $checkHash=(Get-FileHash -LiteralPath $entry.Path -Algorithm SHA256).Hash
                if($checkHash -ne $entry.Hash) { throw ('Native clock evidence stale: '+$entry.Path) }
            }
            if(!(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet) -or (Select-String -Path $log -Pattern 'RESULT: FAIL' -Quiet)) { throw 'Native clock evidence failed' }
            Write-Host 'Reused completed native clock/reset PASS; all bound inputs unchanged.'
            Get-Content $log | Select-String 'RESULT:|BCLK rising|Gowin PLL model:'
            continue
        }
        & "$ModelSim\vsim.exe" -c -L gowin -do 'run -all; quit -f' "work.$test" 'gowin.GSR' 2>&1 | Set-Content $log
        if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw "$test failed" }
        Get-Content $log | Select-String 'RESULT:|BCLK rising|Gowin PLL model:'
    }
    $log=Join-Path $PSScriptRoot 'production_timing.log'
    & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin -gFAST=0 -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw 'production timing failed' }
    Get-Content $log | Select-String 'RESULT:|fault='
    $log=Join-Path $PSScriptRoot 'core_status_prelock.log'
    & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin -gLOCK_BEFORE_CORE=1 -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw 'pre-core lock mode failed' }
    Get-Content $log | Select-String 'RESULT:|fault='
    $log=Join-Path $PSScriptRoot 'divider_precheck_fault.log'
    & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin -gFAULT=4 -gBAD_REG=127 -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw 'divider precheck failed' }
    Get-Content $log | Select-String 'RESULT:|fault='
    $toneCases=@(
        @{Name='tone_normal'; Args=@('-gPLAY_TONE=1')},
        @{Name='tone_production'; Args=@('-gPLAY_TONE=1','-gFAST=0')},
        @{Name='tone_address_4a'; Args=@('-gPLAY_TONE=1','-gADDRESS=74')},
        @{Name='tone_status_invalid_input'; Args=@('-gPLAY_TONE=1','-gFAULT=7')},
        @{Name='tone_status_runtime_invalid'; Args=@('-gPLAY_TONE=1','-gFAULT=8')},
        @{Name='tone_status_e0_ws_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=10')},
        @{Name='tone_status_e0_sd_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=11')},
        @{Name='tone_status_e0_decoder_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=12')},
        @{Name='tone_volume_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=3','-gBAD_REG=87')},
        @{Name='tone_volume_readback'; Args=@('-gPLAY_TONE=1','-gFAULT=4','-gBAD_REG=87')},
        @{Name='tone_id_read_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=9')},
        @{Name='tone_dac_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=13')},
        @{Name='tone_dac_readback'; Args=@('-gPLAY_TONE=1','-gFAULT=14')},
        @{Name='tone_unmute_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=15')},
        @{Name='tone_unmute_readback'; Args=@('-gPLAY_TONE=1','-gFAULT=16')},
        @{Name='tone_decoder_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=17')},
        @{Name='tone_decoder_readback'; Args=@('-gPLAY_TONE=1','-gFAULT=18')},
        @{Name='tone_status_ea_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=19')},
        @{Name='tone_status_eb_nack'; Args=@('-gPLAY_TONE=1','-gFAULT=20')}
    )
    foreach($case in $toneCases) {
        $log=Join-Path $PSScriptRoot ($case.Name+'.log')
        $caseArgs=$case.Args
        & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin @caseArgs -do 'run -all; quit -f' work.tb_bclk_only 'gowin.GSR' 2>&1 | Set-Content $log
        if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw ($case.Name+' failed') }
        Get-Content $log | Select-String 'RESULT:|fault='
    }
    $log=Join-Path $PSScriptRoot 'tone_serial.log'
    & "$ModelSim\vsim.exe" -c -do 'run -all; quit -f' work.tb_tone_serial 'gowin.GSR' 2>&1 | Set-Content $log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw 'I2S serial waveform test failed' }
    Get-Content $log | Select-String 'RESULT:|Decoded'
    foreach($stage in 1..4) {
        $log=Join-Path $PSScriptRoot "fpga_wait_$stage.log"
        & "$ModelSim\vsim.exe" -c -L gowin_fast -L gowin "-gBLOCK_STAGE=$stage" -do 'run -all; quit -f' work.tb_fpga_wait 'gowin.GSR' 2>&1 | Set-Content $log
        if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern 'RESULT: PASS' -Quiet)) { Get-Content $log; throw "FPGA wait stage $stage failed" }
        Get-Content $log | Select-String 'RESULT:|Blocked stage='
    }
    Write-Host 'All 38 regression cases passed.'  
} finally { Pop-Location }
