param([string]$Gowin='D:\Program Files\Gowin\Gowin_V1.9.12.04_x64\IDE\bin\gw_sh.exe')
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    & $Gowin build.tcl 2>&1 | Tee-Object -FilePath build.log
    if($LASTEXITCODE -ne 0 -or !(Select-String -Path build.log -Pattern 'Bitstream generation completed' -Quiet)) {
        throw 'Gowin build failed; see build.log'
    }
    Get-FileHash -Algorithm SHA256 '.\impl\pnr\es9081_bclk_only.fs'
} finally { Pop-Location }
