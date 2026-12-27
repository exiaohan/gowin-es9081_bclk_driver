param(
    [string]$ModelSim='D:\Program Files\Modelsim\win64',
    [string]$GowinSimLib='D:\Program Files\Gowin\Gowin_V1.9.12.04_x64\IDE\simlib\gw5a\prim_sim.v'
)
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    if(!(Test-Path '.\gowin')) { & "$ModelSim\vlib.exe" gowin }
    & "$ModelSim\vlog.exe" -quiet -work gowin $GowinSimLib
    if($LASTEXITCODE -ne 0) { throw 'Vendor models compile failed' }
    if(!(Test-Path '.\pnr_phase')) { & "$ModelSim\vlib.exe" pnr_phase }
    & "$ModelSim\vlog.exe" -quiet -work pnr_phase '..\impl\pnr\es9081_bclk_only.vo' '..\src\es9081_tone.v' '..\tb\tb_postroute_phase.v'
    if($LASTEXITCODE -ne 0) { throw 'Routed netlist compile failed' }
    & "$ModelSim\vsim.exe" -c -L gowin -l routed_phase_transcript -do 'force /GSR/GSRI 0; run 10 ns; force /GSR/GSRI 1; run -all; quit -f' pnr_phase.tb_postroute_phase gowin.GSR 2>&1 | Set-Content '.\postroute_phase.log'
    if($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath '.\postroute_phase.log' -Pattern 'RESULT: PASS' -Quiet) -or (Select-String -LiteralPath '.\postroute_phase.log' -Pattern 'RESULT: FAIL' -Quiet)) {
        Get-Content '.\postroute_phase.log';throw 'Routed audio phase failed'
    }
    Get-Content '.\postroute_phase.log' | Select-String 'RESULT:|Errors:'
} finally { Pop-Location }
