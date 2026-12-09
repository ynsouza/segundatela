# ================================================================
#  Café por conta do Fumazza - Padaria Silmar
#  Carregado pelo TelaCliente.ps1 (e pelo TestarFumazza.ps1).
#  Regra: venda do balcão com total igual ou maior que o mínimo E 1 café coado pequeno
#  na comanda -> o café sai por conta do Fumazza (parceiro). Quem confere a regra é o
#  servidor (lê a venda e os itens na ConnectPlug); este arquivo só pergunta e mostra.
#   - AO VIVO (config.json -> fumazza.aviso_vivo): com a comanda/venda aberta, pergunta ao
#     servidor a cada poucos segundos (ação fumazza-comanda) e, se já valer, a tela do
#     cliente mostra "Seu café é por conta do Fumazza".
#   - AO FINALIZAR a venda: pede o registro (ação fumazza-cafe), imprime o cupom e mostra
#     o aviso na tela.
#  Usa a mesma chave do sorteio (sorteio.chave) e o mesmo endereço do servidor (sorteio.funcao_url).
#  Guia: docs/FUMAZZA_CAFE.md no repositório da loja (padaria-silmar) e LEIA-ME.txt.
# ================================================================

$ArqChaveFz = Join-Path $Pasta 'sorteio.chave'
$script:FzOk = $false
$script:JobFz = $null
$script:JobFzInicio = $null
$script:UltimoFzEm = [DateTime]::MinValue
$script:JobFzVivo = $null
$script:JobFzVivoInicio = $null
$script:UltimoFzVivoEm = [DateTime]::MinValue

try {
  Add-Type -AssemblyName System.Drawing
  if (-not ('CafeImpresso' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition ([IO.File]::ReadAllText((Join-Path $Pasta 'fumazza.cs'), [Text.Encoding]::UTF8))
  }
  $script:FzOk = $true
} catch {
  Registrar ('Café Fumazza: não consegui carregar a impressão: ' + $_.Exception.Message)
}

# Só funciona com o Fumazza ligado no config.json E com a chave nesta pasta
function FumazzaAtivo {
  $f = $Cfg.fumazza
  if (-not $f) { return $false }
  if (-not [bool]$f.ativo) { return $false }
  return (Test-Path -LiteralPath $ArqChaveFz)
}

# Endereço do servidor e chave pública: do bloco "fumazza", ou do bloco "sorteio" se faltar
function FumazzaConexao {
  $f = $Cfg.fumazza
  $s = $Cfg.sorteio
  $url = [string]$f.funcao_url
  if (-not $url -and $s) { $url = [string]$s.funcao_url }
  $anon = [string]$f.chave_publica
  if (-not $anon -and $s) { $anon = [string]$s.chave_publica }
  if ((-not $url) -or (-not $anon)) { return $null }
  return @{ url = $url; anon = $anon }
}

# Aviso que a tela do cliente mostra agora: '' (nenhum), 'vivo' (comanda aberta) ou 'cupom' (venda finalizada)
function FumazzaFase {
  if ($Estado.fumazzaAte -and ((Get-Date) -lt $Estado.fumazzaAte)) { return [string]$Estado.fumazzaFase }
  return ''
}

# Roda em outro processo (Start-Job): fala com o servidor e, no pedido de registro, tenta de novo
# enquanto a venda nova ainda não apareceu na ConnectPlug ("aguardando"). Devolve o resultado em JSON.
$BlocoFz = {
  param($url, $anon, $chave, $acao, $pedido, $tentativas, $espera)
  $ErrorActionPreference = 'Stop'
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
  $dados = @{ action = $acao; chave = $chave }
  if ($pedido) { $dados.pedido = $pedido }
  $corpo = [Text.Encoding]::UTF8.GetBytes(($dados | ConvertTo-Json -Compress))
  $cab = @{ apikey = $anon; Authorization = ('Bearer ' + $anon) }
  $ultimo = $null
  for ($i = 1; $i -le $tentativas; $i++) {
    try {
      $r = Invoke-RestMethod -Method Post -Uri $url -Headers $cab -ContentType 'application/json; charset=utf-8' -Body $corpo -TimeoutSec 20
      $ultimo = $r
      if ($r.ok) { break }
      if ($r.motivo -ne 'aguardando') { break }
    } catch {
      $ultimo = @{ ok = $false; motivo = 'erro'; error = [string]$_.Exception.Message }
    }
    if ($i -lt $tentativas) { Start-Sleep -Seconds $espera }
  }
  if (-not $ultimo) { $ultimo = @{ ok = $false; motivo = 'sem_resposta' } }
  $ultimo | ConvertTo-Json -Compress -Depth 5
}

# Chamado quando o PDV avisa "A venda foi finalizada com sucesso"
function IniciarFumazza {
  try {
    if (-not (FumazzaAtivo)) { return }
    if ($script:JobFz) { Registrar 'Café Fumazza: ainda há um pedido em andamento; ignorei este.'; return }
    # o mesmo aviso pode aparecer duas vezes no registro do PDV
    if (((Get-Date) - $script:UltimoFzEm).TotalSeconds -lt 15) { return }
    $c = FumazzaConexao
    if (-not $c) { Registrar 'Café Fumazza: faltam funcao_url e chave_publica em config.json (fumazza ou sorteio).'; return }
    $chave = ([IO.File]::ReadAllText($ArqChaveFz)).Trim()
    $tent = [int]$Cfg.fumazza.tentativas
    if ($tent -lt 1) { $tent = 6 }
    $script:UltimoFzEm = Get-Date
    $pedido = [Guid]::NewGuid().ToString('N')
    $script:JobFz = Start-Job -ScriptBlock $BlocoFz -ArgumentList $c.url, $c.anon, $chave, 'fumazza-cafe', $pedido, $tent, 4
    $script:JobFzInicio = Get-Date
    Registrar ('Café Fumazza: pedido ' + $pedido.Substring(0, 8) + ' enviado.')
  } catch {
    Registrar ('Café Fumazza: não consegui pedir o registro: ' + $_.Exception.Message)
  }
}

# Chamado a cada volta do laço principal: confere se a resposta do registro chegou
function VerificarFumazza {
  if (-not $script:JobFz) { return }
  $j = $script:JobFz
  if (($j.State -eq 'Running') -or ($j.State -eq 'NotStarted')) {
    if (((Get-Date) - $script:JobFzInicio).TotalSeconds -gt 90) {
      $script:JobFz = $null
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      Registrar 'Café Fumazza: o servidor demorou demais; desisti desta venda.'
    }
    return
  }
  $script:JobFz = $null
  $estado = [string]$j.State
  try {
    $txt = ''
    if ($estado -eq 'Completed') { $txt = ((Receive-Job $j | Out-String)).Trim() }
    Remove-Job $j -Force -ErrorAction SilentlyContinue
    if (-not $txt) { Registrar ('Café Fumazza: sem resposta (' + $estado + ').'); return }
    $r = $txt | ConvertFrom-Json
    if ($r.ok) {
      Registrar ('Café Fumazza: venda ' + [string]$r.venda + ' (R$ ' + [string]$r.total + ') tem café por conta do Fumazza.')
      $seg = [int]$Cfg.fumazza.segundos_tela
      if ($seg -le 0) { $seg = 25 }
      $Estado.fumazzaFase = 'cupom'
      $Estado.fumazzaAte = (Get-Date).AddSeconds($seg)
      ImprimirCafe $r
    } else {
      $m = [string]$r.motivo
      if ($r.error) { $m = $m + ' - ' + [string]$r.error }
      Registrar ('Café Fumazza: esta venda não gerou café (' + $m + ')')
    }
  } catch {
    Registrar ('Café Fumazza: erro ao ler a resposta: ' + $_.Exception.Message)
  }
}

# Aviso ao vivo: chamado a cada volta do laço principal. Só pergunta enquanto há venda/comanda aberta.
function VerificarFumazzaVivo {
  try {
    $f = $Cfg.fumazza
    if (-not $f) { return }
    $int = [int]$f.intervalo_aviso_segundos
    if ($int -lt 4) { $int = 8 }

    # 1) chegou a resposta da pergunta anterior?
    if ($script:JobFzVivo) {
      $j = $script:JobFzVivo
      if (($j.State -eq 'Running') -or ($j.State -eq 'NotStarted')) {
        if (((Get-Date) - $script:JobFzVivoInicio).TotalSeconds -gt 40) {
          $script:JobFzVivo = $null
          Stop-Job $j -ErrorAction SilentlyContinue
          Remove-Job $j -Force -ErrorAction SilentlyContinue
        }
        return
      }
      $script:JobFzVivo = $null
      $txt = ''
      if ([string]$j.State -eq 'Completed') { $txt = ((Receive-Job $j | Out-String)).Trim() }
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      if ($txt) {
        $r = $txt | ConvertFrom-Json
        if ($r.ok -and $r.elegivel) {
          if ((FumazzaFase) -ne 'vivo') { Registrar ('Café Fumazza: a comanda já tem café e R$ ' + [string]$r.total + ' - aviso na tela do cliente.') }
          $Estado.fumazzaFase = 'vivo'
          $Estado.fumazzaAte = (Get-Date).AddSeconds(3 * $int)
        } elseif ($Estado.fumazzaFase -eq 'vivo') {
          # tirou o café (ou o valor caiu abaixo do mínimo): o aviso sai
          $Estado.fumazzaAte = $null
        }
      }
    }

    # 2) aviso ao vivo só vale com a venda/comanda na tela; saiu de lá, apaga o aviso ao vivo
    if (($Estado.cena -ne 'itens') -and ($Estado.cena -ne 'comanda')) {
      if ($Estado.fumazzaFase -eq 'vivo') { $Estado.fumazzaAte = $null }
      return
    }
    if (-not [bool]$f.aviso_vivo) { return }
    if (-not (FumazzaAtivo)) { return }
    if (((Get-Date) - $script:UltimoFzVivoEm).TotalSeconds -lt $int) { return }
    $c = FumazzaConexao
    if (-not $c) { return }
    $chave = ([IO.File]::ReadAllText($ArqChaveFz)).Trim()
    $script:UltimoFzVivoEm = Get-Date
    $script:JobFzVivo = Start-Job -ScriptBlock $BlocoFz -ArgumentList $c.url, $c.anon, $chave, 'fumazza-comanda', '', 1, 1
    $script:JobFzVivoInicio = Get-Date
  } catch {
    Registrar ('Café Fumazza: erro no aviso ao vivo: ' + $_.Exception.Message)
  }
}

# Monta o cupom e manda para a impressora (config.json -> fumazza.impressora; vazio = a do sorteio; vazio = padrão do Windows)
function ImprimirCafe($r) {
  try {
    if (-not $script:FzOk) { Registrar 'Café Fumazza: impressão indisponível (fumazza.cs não carregou).'; return }
    $f = $Cfg.fumazza
    $s = $Cfg.sorteio
    $d = New-Object DadosCafe
    if ([string]$f.cupom_titulo) { $d.Titulo = [string]$f.cupom_titulo }
    if ([string]$f.cupom_item) { $d.Item = [string]$f.cupom_item }
    $d.Texto = 'Cortesia do Fumazza para você!' + "`n" + 'O café desta venda é por conta do Fumazza.'
    if ([string]$f.cupom_texto) { $d.Texto = ([string]$f.cupom_texto) -replace '\\n', "`n" }
    $d.Aviso = 'Mostre este cupom ao caixa'
    if ([string]$f.cupom_aviso) { $d.Aviso = [string]$f.cupom_aviso }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $venda = ''
    if ($r.venda) { $venda = 'Venda nº ' + [string]$r.venda + ' · ' }
    $d.Rodape = $venda + (Get-Date).ToString('dd/MM/yyyy HH:mm', $inv)

    $imp = [string]$f.impressora
    if (-not $imp -and $s) { $imp = [string]$s.impressora }
    $larg = [single]72
    if ([double]$f.papel_largura_mm -gt 0) { $larg = [single]$f.papel_largura_mm }
    elseif ($s -and ([double]$s.papel_largura_mm -gt 0)) { $larg = [single]$s.papel_largura_mm }
    $alt = [single]0
    if ([double]$f.papel_altura_mm -gt 0) { $alt = [single]$f.papel_altura_mm }
    elseif ($s -and ([double]$s.papel_altura_mm -gt 0)) { $alt = [single]$s.papel_altura_mm }
    $copias = [int]$f.copias
    if ($copias -lt 1) { $copias = 1 }
    for ($c = 1; $c -le $copias; $c++) { [CafeImpresso]::Imprimir($imp, $larg, $alt, $d) }
    Registrar ('Café Fumazza: cupom enviado para a impressora ' + $(if ($imp) { $imp } else { '(padrão)' }) + '.')
  } catch {
    Registrar ('Café Fumazza: NÃO imprimiu o cupom: ' + $_.Exception.Message)
  }
}
