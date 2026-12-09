# ================================================================
#  Imprime um cupom de TESTE do café por conta do Fumazza (não registra nada de verdade).
#  Use para conferir a impressora e o tamanho do cupom.
#  Atalho: TestarFumazza.bat
# ================================================================
$ErrorActionPreference = 'Stop'
$Pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
function Registrar([string]$msg) { Write-Host $msg }
$Cfg = ([IO.File]::ReadAllText((Join-Path $Pasta 'config.json'), [Text.Encoding]::UTF8)) | ConvertFrom-Json
. (Join-Path $Pasta 'fumazza.ps1')

Write-Host ''
Write-Host 'Impressoras instaladas neste computador:'
Add-Type -AssemblyName System.Drawing
foreach ($p in [System.Drawing.Printing.PrinterSettings]::InstalledPrinters) { Write-Host ('  - ' + $p) }
Write-Host ''
$imp = [string]$Cfg.fumazza.impressora
if (-not $imp) { $imp = [string]$Cfg.sorteio.impressora }
if ($imp) { Write-Host ('Impressora do config.json: ' + $imp) } else { Write-Host 'Impressora do config.json: (vazia) - será usada a impressora padrão do Windows.' }

$exemplo = [pscustomobject]@{ ok = $true; venda = 'teste'; total = 30 }
Write-Host 'Imprimindo o cupom de teste...'
ImprimirCafe $exemplo
Write-Host 'Pronto. Se não saiu nada, veja o arquivo registro.log desta pasta.'
