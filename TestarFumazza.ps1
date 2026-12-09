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
$ipPed = ([string]$Cfg.fumazza.impressora_pedido_ip).Trim()
if ($ipPed) {
  $portaPed = [int]$Cfg.fumazza.impressora_pedido_porta; if ($portaPed -lt 1) { $portaPed = 9100 }
  Write-Host ''
  Write-Host ('Impressora dos pedidos por IP: ' + $ipPed + ':' + $portaPed)
  $tcp = New-Object Net.Sockets.TcpClient
  try {
    $ar = $tcp.BeginConnect($ipPed, $portaPed, $null, $null)
    if ($ar.AsyncWaitHandle.WaitOne(5000) -and $tcp.Connected) { Write-Host '  -> a impressora respondeu na rede.' } else { Write-Host '  -> a impressora NAO respondeu em 5 segundos. Confira o IP, o cabo/Wi-Fi e se ela esta ligada.' }
  } catch { Write-Host ('  -> nao consegui conectar: ' + $_.Exception.Message) } finally { $tcp.Close() }
  Write-Host 'Imprimindo um cupom de teste por IP...'
  $exemploIp = [pscustomobject]@{ ok = $true; venda = 'teste IP'; total = 30 }
  ImprimirCafe $exemploIp '' $ipPed
} elseif ($impPed) {
  Write-Host ''
  Write-Host ('Impressora dos pedidos (impressora_pedido): ' + $impPed)
  Write-Host 'Imprimindo um cupom de teste nela...'
  $exemploPed = [pscustomobject]@{ ok = $true; venda = 'teste pedido'; total = 30 }
  ImprimirCafe $exemploPed $impPed
} else {
  Write-Host ''
  Write-Host 'impressora_pedido está vazio: os cupons feitos no lançamento do pedido sairão na impressora acima.'
  Write-Host 'Para imprimir na impressora de rede dos pedidos: coloque o IP dela em "impressora_pedido_ip" (ex.: "192.168.0.50") ou copie o nome exato de uma das impressoras listadas para "impressora_pedido", no config.json (bloco fumazza).'
}
Write-Host 'Pronto. Se não saiu nada, veja o arquivo registro.log desta pasta.'
