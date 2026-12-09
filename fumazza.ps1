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
#  Usa a mesma chave do sorteio (sorteio.chave); a função é a "fumazza" (fumazza.funcao_url).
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
$script:JobFzPag = $null
$script:JobFzPagInicio = $null
$script:JobFzPed = $null
$script:JobFzPedInicio = $null
$script:UltimoFzPedEm = [DateTime]::MinValue
$script:JobsConfPed = New-Object System.Collections.ArrayList
$script:AvisoOk = $false
$script:AvisoAtual = ''

try {
  Add-Type -AssemblyName System.Drawing
  if (-not ('CafeImpresso' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition ([IO.File]::ReadAllText((Join-Path $Pasta 'fumazza.cs'), [Text.Encoding]::UTF8))
  }
  $script:FzOk = $true
} catch {
  Registrar ('Café Fumazza: não consegui carregar a impressão: ' + $_.Exception.Message)
}

# Aviso para a operadora no monitor principal (fumazza-aviso.cs). Se não compilar, o resto segue sem ele.
try {
  Add-Type -AssemblyName System.Windows.Forms
  if (-not ('AvisoCaixa' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing', 'System.Windows.Forms' -TypeDefinition ([IO.File]::ReadAllText((Join-Path $Pasta 'fumazza-aviso.cs'), [Text.Encoding]::UTF8))
  }
  $script:AvisoOk = $true
} catch {
  Registrar ('Café Fumazza: não consegui carregar o aviso do monitor principal: ' + $_.Exception.Message)
}

# Só funciona com o Fumazza ligado no config.json E com a chave nesta pasta
function FumazzaAtivo {
  $f = $Cfg.fumazza
  if (-not $f) { return $false }
  if (-not [bool]$f.ativo) { return $false }
  return (Test-Path -LiteralPath $ArqChaveFz)
}

# Endereço da função fumazza (config.json -> fumazza.funcao_url) e chave pública (do bloco "fumazza", ou do "sorteio" se faltar)
function FumazzaConexao {
  $f = $Cfg.fumazza
  $s = $Cfg.sorteio
  $url = [string]$f.funcao_url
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
  param($url, $anon, $chave, $acao, $pedido, $tentativas, $espera, $extra)
  $ErrorActionPreference = 'Stop'
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
  $dados = @{ action = $acao; chave = $chave }
  if ($pedido) { $dados.pedido = $pedido }
  if ($extra) { foreach ($k in @($extra.Keys)) { $dados[$k] = $extra[$k] } }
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
    if (-not $c) { Registrar 'Café Fumazza: faltam funcao_url e chave_publica em config.json (bloco fumazza).'; return }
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
      # tela cheia do parceiro no lugar da avaliação (se ainda não estava nela)
      if ((FumazzaTelaCheia) -and ($Estado.cena -eq 'qr')) { MudarCena 'fumazza' 'venda finalizada com café por conta do Fumazza' }
      if (($Estado.cena -eq 'fumazza') -and $Estado.pago -and ((-not $Estado.qrAte) -or ($Estado.qrAte -lt $Estado.fumazzaAte))) { $Estado.qrAte = $Estado.fumazzaAte }
      if ($r.ja_impresso) { Registrar 'Café Fumazza: o cupom desta venda já saiu quando o pedido foi lançado; não imprimi outro.' }
      else { [void](ImprimirCafe $r) }
    } else {
      $m = [string]$r.motivo
      if ($r.error) { $m = $m + ' - ' + [string]$r.error }
      Registrar ('Café Fumazza: esta venda não gerou café (' + $m + ')')
      # a tela do parceiro já estava na frente por engano: volta para a avaliação
      if ($Estado.cena -eq 'fumazza') { $Estado.fumazzaAte = $null; MudarCena 'qr' 'a venda não gerou café do Fumazza' }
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

# A tela cheia do parceiro está ligada? (config.json -> fumazza.tela_pagamento; ausente = ligada)
function FumazzaTelaCheia {
  $f = $Cfg.fumazza
  if (-not $f) { return $false }
  if (($null -ne $f.tela_pagamento) -and (-not [bool]$f.tela_pagamento)) { return $false }
  return $true
}

# Textos da tela cheia (vão no /estado; o que faltar usa o padrão que está em web/index.html)
function FumazzaTela {
  $f = $Cfg.fumazza
  if (-not $f) { return $null }
  return @{
    titulo = [string]$f.tela_titulo; texto = [string]$f.tela_texto; endereco = [string]$f.tela_endereco
    horario = [string]$f.tela_horario; instagram = [string]$f.tela_instagram
    aviso_cupom = [string]$f.tela_aviso_cupom
  }
}

# Chamado quando o PDV entra na tela de pagamento (rota checkout*). Devolve $true se a tela do cliente
# deve esperar a resposta do Fumazza (ou já está na tela do parceiro); $false = segue a avaliação normal.
function IniciarFumazzaPagamento([string]$rota) {
  try {
    if (-not (FumazzaTelaCheia)) { return $false }
    if (-not (FumazzaAtivo)) { return $false }
    if (($Estado.cena -eq 'fumazza') -or ($Estado.fzPag -eq 'esperando')) { return $true }
    if (($Estado.cena -eq 'qr') -or $Estado.pago) { return $false }
    # o aviso ao vivo já sabe que a comanda vale o café: entra direto
    if ((FumazzaFase) -eq 'vivo') {
      $Estado.fzPag = 'sim'
      $Estado.fumazzaFase = 'pagamento'
      $Estado.fumazzaAte = (Get-Date).AddMinutes(10)
      MudarCena 'fumazza' ('PDV entrou no pagamento: ' + $rota + ' (a comanda vale o café)')
      return $true
    }
    $c = FumazzaConexao
    if (-not $c) { return $false }
    if ($script:JobFzPag) { Stop-Job $script:JobFzPag -ErrorAction SilentlyContinue; Remove-Job $script:JobFzPag -Force -ErrorAction SilentlyContinue; $script:JobFzPag = $null }
    $chave = ([IO.File]::ReadAllText($ArqChaveFz)).Trim()
    $script:JobFzPag = Start-Job -ScriptBlock $BlocoFz -ArgumentList $c.url, $c.anon, $chave, 'fumazza-comanda', '', 1, 1
    $script:JobFzPagInicio = Get-Date
    $Estado.fzPag = 'esperando'
    Registrar ('Café Fumazza: PDV entrou no pagamento (' + $rota + '); conferindo se a venda tem café por conta do Fumazza.')
    return $true
  } catch {
    Registrar ('Café Fumazza: erro ao conferir o pagamento: ' + $_.Exception.Message)
    $Estado.fzPag = ''
    return $false
  }
}

# Chamado a cada volta do laço principal: chegou a resposta da conferência feita ao entrar no pagamento?
function VerificarFumazzaPagamento {
  try {
    if (-not $script:JobFzPag) { return }
    $j = $script:JobFzPag
    $espera = [int]$Cfg.fumazza.espera_pagamento_segundos
    if ($espera -lt 2) { $espera = 5 }
    if (($j.State -eq 'Running') -or ($j.State -eq 'NotStarted')) {
      if (((Get-Date) - $script:JobFzPagInicio).TotalSeconds -le $espera) { return }
      $script:JobFzPag = $null
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      if ($Estado.fzPag -eq 'esperando') {
        $Estado.fzPag = 'nao'
        Registrar 'Café Fumazza: o servidor demorou para responder; segue a avaliação normal.'
        if (($Estado.cena -ne 'qr') -and ($Estado.cena -ne 'fumazza')) { MudarCena 'qr' 'pagamento (sem resposta do Fumazza)' }
      }
      return
    }
    $script:JobFzPag = $null
    $txt = ''
    if ([string]$j.State -eq 'Completed') { $txt = ((Receive-Job $j | Out-String)).Trim() }
    Remove-Job $j -Force -ErrorAction SilentlyContinue
    if ($Estado.fzPag -ne 'esperando') { return }   # a venda mudou enquanto a resposta vinha
    $vale = $false
    $motivo = 'sem resposta'
    if ($txt) {
      $r = $txt | ConvertFrom-Json
      $vale = [bool]($r.ok -and $r.elegivel)
      $motivo = [string]$r.motivo
      if ($r.error) { $motivo = $motivo + ' - ' + [string]$r.error }
    }
    if ($vale) {
      Registrar ('Café Fumazza: a venda tem café e R$ ' + [string]$r.total + ' - tela do Fumazza no pagamento.')
      $Estado.fzPag = 'sim'
      $Estado.fumazzaFase = 'pagamento'
      $Estado.fumazzaAte = (Get-Date).AddMinutes(10)
      MudarCena 'fumazza' 'a venda tem café por conta do Fumazza'
    } else {
      Registrar ('Café Fumazza: esta venda não tem café por conta do Fumazza (' + $motivo + ').')
      $Estado.fzPag = 'nao'
      if (($Estado.cena -ne 'qr') -and ($Estado.cena -ne 'fumazza')) { MudarCena 'qr' 'pagamento sem café do Fumazza' }
    }
  } catch {
    Registrar ('Café Fumazza: erro ao ler a conferência do pagamento: ' + $_.Exception.Message)
    $Estado.fzPag = 'nao'
    if (($Estado.cena -ne 'qr') -and ($Estado.cena -ne 'fumazza')) { MudarCena 'qr' 'pagamento (erro na conferência do Fumazza)' }
  }
}

# Aviso no monitor principal (o do PDV): fica na frente, sem tirar o foco do PDV nem bloquear o mouse.
#   com o café valendo (comanda aberta ou pagamento)  -> "Abata 1 café coado pequeno"
#   venda finalizada e cupom impresso                  -> "Cupom impresso: entregue ao cliente"
# Chamado a cada volta do laço principal. config.json -> fumazza: aviso_caixa (true/false),
# aviso_caixa_titulo, aviso_caixa_texto, aviso_caixa_cupom, aviso_caixa_posicao ("topo" ou "baixo").
function AtualizarAvisoCaixa {
  try {
    if (-not $script:AvisoOk) { return }
    $f = $Cfg.fumazza
    $quer = ''
    if ($f -and (($null -eq $f.aviso_caixa) -or [bool]$f.aviso_caixa)) {
      $fase = FumazzaFase
      if (($fase -eq 'vivo') -or ($fase -eq 'pagamento')) { $quer = 'abater' }
      elseif ($fase -eq 'cupom') { $quer = 'cupom' }
    }
    if ($quer -eq $script:AvisoAtual) { return }
    $script:AvisoAtual = $quer
    if ($quer -eq '') { [AvisoCaixa]::Esconder(); return }
    $titulo = 'Café por conta do Fumazza'
    if ([string]$f.aviso_caixa_titulo) { $titulo = [string]$f.aviso_caixa_titulo }
    $pos = 'topo'
    if ([string]$f.aviso_caixa_posicao -eq 'baixo') { $pos = 'baixo' }
    if ($quer -eq 'abater') {
      $texto = 'Abata 1 café coado pequeno'
      if ([string]$f.aviso_caixa_texto) { $texto = [string]$f.aviso_caixa_texto }
      [AvisoCaixa]::Mostrar($titulo, $texto, 'Cortesia do parceiro Fumazza', $pos)
    } else {
      $texto = 'Cupom impresso: entregue ao cliente'
      if ([string]$f.aviso_caixa_cupom) { $texto = [string]$f.aviso_caixa_cupom }
      [AvisoCaixa]::Mostrar($titulo, $texto, 'Venda registrada para a cobrança do Fumazza', $pos)
    }
  } catch {
    Registrar ('Café Fumazza: erro no aviso do monitor principal: ' + $_.Exception.Message)
  }
}

# Monta o cupom e manda para a impressora (config.json -> fumazza.impressora; vazio = a do sorteio; vazio = padrão do Windows).
# Com $ipEscolhido (térmica de rede), manda direto pelo IP/porta 9100 em ESC/POS, sem a impressora estar instalada no Windows.
function ImprimirCafe($r, [string]$impressoraEscolhida = '', [string]$ipEscolhido = '') {
  try {
    if (-not $script:FzOk) { Registrar 'Café Fumazza: impressão indisponível (fumazza.cs não carregou).'; return $false }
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

    $imp = $impressoraEscolhida
    if (-not $imp) { $imp = [string]$f.impressora }
    if (-not $imp -and $s) { $imp = [string]$s.impressora }
    $larg = [single]72
    if ([double]$f.papel_largura_mm -gt 0) { $larg = [single]$f.papel_largura_mm }
    elseif ($s -and ([double]$s.papel_largura_mm -gt 0)) { $larg = [single]$s.papel_largura_mm }
    $alt = [single]0
    if ([double]$f.papel_altura_mm -gt 0) { $alt = [single]$f.papel_altura_mm }
    elseif ($s -and ([double]$s.papel_altura_mm -gt 0)) { $alt = [single]$s.papel_altura_mm }
    $copias = [int]$f.copias
    if ($copias -lt 1) { $copias = 1 }
    $ipEscolhido = $ipEscolhido.Trim()
    if ($ipEscolhido) {
      $porta = [int]$f.impressora_pedido_porta; if ($porta -lt 1) { $porta = 9100 }
      $pontos = [int]$f.impressora_pedido_pontos; if ($pontos -lt 8) { $pontos = 576 }
      $corte = $true
      if (($null -ne $f.impressora_pedido_corte) -and (-not [bool]$f.impressora_pedido_corte)) { $corte = $false }
      for ($c = 1; $c -le $copias; $c++) { [CafeImpresso]::ImprimirPorIp($ipEscolhido, $porta, $pontos, $corte, $d) }
      Registrar ('Café Fumazza: cupom enviado pela rede para ' + $ipEscolhido + ':' + $porta + '.')
      return $true
    }
    for ($c = 1; $c -le $copias; $c++) { [CafeImpresso]::Imprimir($imp, $larg, $alt, $d) }
    Registrar ('Café Fumazza: cupom enviado para a impressora ' + $(if ($imp) { $imp } else { '(padrão)' }) + '.')
    return $true
  } catch {
    Registrar ('Café Fumazza: NÃO imprimiu o cupom: ' + $_.Exception.Message)
    return $false
  }
}

# ---------- cupom impresso assim que a atendente lança o pedido com café ----------
# As atendentes lançam o pedido em tablet/celular/outro PC (a ConnectPlug imprime o pedido na impressora de rede
# como sempre). Este programa consulta a função "fumazza" a cada poucos segundos; quando uma comanda aberta já tem
# café + o valor mínimo e ainda não teve cupom, imprime o cupom do Fumazza logo depois do pedido.
# config.json -> fumazza: imprimir_no_pedido (true/false), intervalo_pedidos_segundos (10), pedidos_origens (["pdv"]),
# impressora_pedido_ip (térmica de rede, ex.: "192.168.0.50"; manda direto, sem instalar no Windows; porta em impressora_pedido_porta, padrão 9100;
# largura em impressora_pedido_pontos, 576 = 80 mm, 384 = 58 mm; impressora_pedido_corte true/false) OU
# impressora_pedido (nome da impressora de rede instalada no Windows). Vazios = a impressora do cupom comum.
function VerificarFumazzaPedidos {
  try {
    $f = $Cfg.fumazza
    if (-not $f) { return }
    # 1) chegou a resposta da consulta anterior?
    if ($script:JobFzPed) {
      $j = $script:JobFzPed
      if (($j.State -eq 'Running') -or ($j.State -eq 'NotStarted')) {
        if (((Get-Date) - $script:JobFzPedInicio).TotalSeconds -gt 60) {
          $script:JobFzPed = $null
          Stop-Job $j -ErrorAction SilentlyContinue
          Remove-Job $j -Force -ErrorAction SilentlyContinue
        }
      } else {
        $script:JobFzPed = $null
        $txt = ''
        if ([string]$j.State -eq 'Completed') { $txt = ((Receive-Job $j | Out-String)).Trim() }
        Remove-Job $j -Force -ErrorAction SilentlyContinue
        if ($txt) { ImprimirCuponsDosPedidos ($txt | ConvertFrom-Json) }
      }
    }
    # 2) limpa as confirmações já terminadas
    for ($i = $script:JobsConfPed.Count - 1; $i -ge 0; $i--) {
      $jc = $script:JobsConfPed[$i]
      if (($jc.State -ne 'Running') -and ($jc.State -ne 'NotStarted')) {
        Remove-Job $jc -Force -ErrorAction SilentlyContinue
        $script:JobsConfPed.RemoveAt($i)
      }
    }
    # 3) hora de perguntar de novo?
    if ($script:JobFzPed) { return }
    if (($null -ne $f.imprimir_no_pedido) -and (-not [bool]$f.imprimir_no_pedido)) { return }
    if (-not (FumazzaAtivo)) { return }
    $int = [int]$f.intervalo_pedidos_segundos
    if ($int -lt 5) { $int = 10 }
    if (((Get-Date) - $script:UltimoFzPedEm).TotalSeconds -lt $int) { return }
    $c = FumazzaConexao
    if (-not $c) { return }
    $chave = ([IO.File]::ReadAllText($ArqChaveFz)).Trim()
    $origens = @('pdv')
    if ($f.pedidos_origens) { $origens = @($f.pedidos_origens | ForEach-Object { [string]$_ }) }
    $script:UltimoFzPedEm = Get-Date
    $script:JobFzPed = Start-Job -ScriptBlock $BlocoFz -ArgumentList $c.url, $c.anon, $chave, 'fumazza-pedidos', '', 1, 1, @{ origens = $origens }
    $script:JobFzPedInicio = Get-Date
  } catch {
    Registrar ('Café Fumazza: erro ao consultar os pedidos: ' + $_.Exception.Message)
  }
}

function ImprimirCuponsDosPedidos($r) {
  try {
    if (-not $r.ok) {
      if (($r.motivo -ne 'desativado') -and ($r.motivo -ne 'encerrado')) { Registrar ('Café Fumazza: consulta de pedidos sem sucesso (' + [string]$r.motivo + ' ' + [string]$r.error + ')') }
      return
    }
    $c = FumazzaConexao
    $chave = ([IO.File]::ReadAllText($ArqChaveFz)).Trim()
    $imp = [string]$Cfg.fumazza.impressora_pedido
    $ip = ([string]$Cfg.fumazza.impressora_pedido_ip).Trim()
    foreach ($cup in @($r.cupons)) {
      if (-not $cup) { continue }
      Registrar ('Café Fumazza: pedido nº ' + [string]$cup.venda + ' (R$ ' + [string]$cup.total + ') tem café por conta do Fumazza - imprimindo o cupom.')
      $res = @(ImprimirCafe $cup $imp $ip)
      $saiu = ($res.Count -gt 0) -and ($res[-1] -eq $true)
      if ($saiu -and $c) {
        $j = Start-Job -ScriptBlock $BlocoFz -ArgumentList $c.url, $c.anon, $chave, 'fumazza-pedido-impresso', '', 3, 2, @{ venda_ref = [string]$cup.venda_ref; impresso = $true }
        [void]$script:JobsConfPed.Add($j)
      }
    }
  } catch {
    Registrar ('Café Fumazza: erro ao imprimir os cupons dos pedidos: ' + $_.Exception.Message)
  }
}
