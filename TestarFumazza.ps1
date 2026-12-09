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
$impPed = [string]$Cfg.fumazza.impressora_pedido
if ($impPed) {
  Write-Host ''
  Write-Host ('Impressora dos pedidos (impressora_pedido): ' + $impPed)
  Write-Host 'Imprimindo um cupom de teste nela...'
  $exemploPed = [pscustomobject]@{ ok = $true; venda = 'teste pedido'; total = 30 }
  ImprimirCafe $exemploPed $impPed
} else {
  Write-Host ''
  Write-Host 'impressora_pedido está vazio: os cupons feitos no lançamento do pedido sairão na impressora acima.'
  Write-Host 'Para imprimir na impressora de rede dos pedidos, copie o nome exato de uma das impressoras listadas para "impressora_pedido" no config.json (bloco fumazza).'
}
Write-Host 'Pronto. Se não saiu nada, veja o arquivo registro.log desta pasta.'
