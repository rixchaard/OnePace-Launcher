# One Pace Launcher (janela) - tudo em um arquivo.
# Coloque ao lado dos .mkv (pastas Legendas e Fontes na mesma pasta).
if ($PSScriptRoot) { $base = $PSScriptRoot }
else { $base = Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
Set-Location -LiteralPath $base
# Se existir a pasta Episodios, os .mkv ficam la (e so ela precisa ser compartilhada)
$pastaVideos = $base
if (Test-Path -LiteralPath (Join-Path $base 'Episodios')) { $pastaVideos = Join-Path $base 'Episodios' }

$Funcoes = @'
function Write-Host {
    param([Parameter(ValueFromRemainingArguments = $true)]$Objects, $ForegroundColor, $BackgroundColor, [switch]$NoNewline)
    Write-Output ("{0}|{1}" -f $ForegroundColor, ($Objects -join ' '))
}
$mkvDirPadrao = 'C:\Program Files\MKVToolNix'
$vlcExe       = 'C:\Program Files\VideoLAN\VLC\vlc.exe'

# Fontes arabes: nao servem para legenda em portugues, nao entram na pasta Fontes
$ignorar = @(
    'A Noor.ttf', 'Aldhabi.ttf', 'Alnaqaaa R.ttf', 'Bahij_Nassim-Bold.ttf',
    'BArabicStyleOP.ttf', 'edilbi-souria.ttf', 'K Farnaz.ttf',
    'KhalidArtbold.TTF', 'rsail.ttf'
)

function Find-Tool {
    param([string]$Nome)
    $p = Join-Path $mkvDirPadrao $Nome
    if (Test-Path -LiteralPath $p) { return $p }
    $c = Get-Command $Nome -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return $null
}

function Pausar {
    Write-Host ''
    [void](Read-Host 'Pressione Enter para voltar ao menu')
}

# ------------------------------------------------------------
#  Fontes
# ------------------------------------------------------------
function Atualizar-Fontes {
    Write-Host ''
    Write-Host '=== Atualizando pasta de fontes ===' -ForegroundColor Cyan
    $mkvmerge   = Find-Tool 'mkvmerge.exe'
    $mkvextract = Find-Tool 'mkvextract.exe'
    if (-not $mkvmerge -or -not $mkvextract) {
        Write-Host '[ERRO] MKVToolNix nao encontrado. Use a opcao 7 do menu.' -ForegroundColor Red
        return
    }
    $destino = Join-Path $base 'Fontes'
    $tmp     = Join-Path $base 'Fontes_tmp'
    New-Item -ItemType Directory -Force $destino | Out-Null
    New-Item -ItemType Directory -Force $tmp | Out-Null

    $videos = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' })
    $n = 0
    Push-Location $tmp
    foreach ($v in $videos) {
        $n++
        Write-Host ("[{0}/{1}] {2}" -f $n, $videos.Count, $v.Name)
        $info = (& $mkvmerge -J $v.FullName | Out-String) | ConvertFrom-Json
        $qtd = 0
        if ($info.attachments) { $qtd = ($info.attachments | Measure-Object).Count }
        if ($qtd -gt 0) {
            $ids = @(1..$qtd | ForEach-Object { "$_" })
            & $mkvextract $v.FullName attachments @ids | Out-Null
        }
    }
    Pop-Location

    $novas = @(Get-ChildItem -LiteralPath $tmp -File | Where-Object {
        ($ignorar -notcontains $_.Name) -and
        -not (Test-Path -LiteralPath (Join-Path $destino $_.Name))
    })
    foreach ($f in $novas) { Copy-Item -LiteralPath $f.FullName -Destination $destino }
    Remove-Item -LiteralPath $tmp -Recurse -Force

    Write-Host ''
    if ($novas.Count -gt 0) {
        Write-Host ("{0} fonte(s) nova(s) adicionada(s):" -f $novas.Count) -ForegroundColor Green
        foreach ($f in $novas) { Write-Host ('  ' + $f.Name) }
    } else {
        Write-Host 'Nenhuma fonte nova. A pasta Fontes ja esta completa.' -ForegroundColor Green
    }
    Write-Host ("Total em Fontes: {0}" -f @(Get-ChildItem -LiteralPath $destino -File).Count)
}

# ------------------------------------------------------------
#  Juntar legendas
# ------------------------------------------------------------
function Juntar-Legendas {
    param([string]$Padrao = '', [string[]]$Somente = @())

    Write-Host ''
    Write-Host '=== Juntando legendas ===' -ForegroundColor Cyan
    $mkvmerge = Find-Tool 'mkvmerge.exe'
    if (-not $mkvmerge) {
        Write-Host '[ERRO] mkvmerge nao encontrado. Use a opcao 7 do menu.' -ForegroundColor Red
        return
    }
    if (-not (Get-Command ffprobe -ErrorAction SilentlyContinue)) {
        Write-Host '[ERRO] ffprobe nao encontrado. Use a opcao 7 do menu e abra o programa de novo.' -ForegroundColor Red
        return
    }
    $pastaLeg = Join-Path $base 'Legendas'
    if (-not (Test-Path -LiteralPath $pastaLeg)) {
        Write-Host '[ERRO] Pasta Legendas nao encontrada ao lado deste programa.' -ForegroundColor Red
        return
    }

    $fontesDir = Join-Path $base 'Fontes'
    $fontes = @()
    if (Test-Path -LiteralPath $fontesDir) {
        $fontes = @(Get-ChildItem -LiteralPath $fontesDir -File)
    }
    if ($fontes.Count -eq 0) {
        Write-Host '[AVISO] Pasta Fontes vazia ou ausente: as fontes originais dos videos serao mantidas.' -ForegroundColor Yellow
    }

    $tmpDir = Join-Path $base 'temp_mux'
    New-Item -ItemType Directory -Force $tmpDir | Out-Null

    $legs = @(Get-ChildItem -LiteralPath $pastaLeg -Recurse -File |
        Where-Object { $_.Extension -eq '.ass' -and $_.BaseName -like ($Padrao + '*') } |
        Sort-Object BaseName)
    $videos = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' })

    if ($Somente.Count) {
        $videos = @($videos | Where-Object { $Somente -contains $_.Name })
        $legs = @($legs | Where-Object { $b = $_.BaseName; @($videos | Where-Object { $_.Name.Contains(' ' + $b + ' [') }).Count -gt 0 })
    }
    $ok = 0; $falha = 0; $semVideo = 0
    foreach ($leg in $legs) {
        $chave = ' ' + $leg.BaseName + ' ['
        $alvos = @($videos | Where-Object { $_.Name.Contains($chave) })
        if ($alvos.Count -eq 0) {
            Write-Host ''
            Write-Host ("[AVISO] Sem video para: " + $leg.Name) -ForegroundColor DarkYellow
            $semVideo++
            continue
        }
        foreach ($v in $alvos) {
            Write-Host ''
            Write-Host ("Juntando: {0}  ->  {1}" -f $leg.Name, $v.Name)

            # Primeira legenda que o video ja tem (a original em ingles), se houver
            $sid = & ffprobe -v error -select_streams s:0 -show_entries stream=index -of csv=p=0 $v.FullName 2>$null |
                Select-Object -First 1

            $saida  = Join-Path $tmpDir $v.Name
            $mkArgs = @('-o', $saida)
            foreach ($f in $fontes) { $mkArgs += @('--attach-file', $f.FullName) }
            if ($sid) {
                $mkArgs += @('--subtitle-tracks', "$sid",
                             '--language',        "${sid}:eng",
                             '--track-name',      "${sid}:English",
                             '--default-track-flag', "${sid}:no")
            } else {
                $mkArgs += '--no-subtitles'
            }
            if ($fontes.Count -gt 0) { $mkArgs += '--no-attachments' }
            $mkArgs += @($v.FullName,
                         '--language', '0:por',
                         '--track-name', '0:PT-BR',
                         '--default-track-flag', '0:yes',
                         $leg.FullName)

            & $mkvmerge @mkArgs
            $codigo = $LASTEXITCODE

            if ($codigo -ge 2 -or -not (Test-Path -LiteralPath $saida)) {
                Write-Host ("[ERRO] Falhou: " + $v.Name) -ForegroundColor Red
                Remove-Item -LiteralPath $saida -Force -ErrorAction SilentlyContinue
                $falha++
            } else {
                try {
                    [System.IO.File]::Replace($saida, $v.FullName, [NullString]::Value)
                    $ok++
                } catch {
                    Write-Host ("[ERRO] Nao consegui substituir (arquivo em uso?): " + $v.Name) -ForegroundColor Red
                    Write-Host ("       " + $_.Exception.Message) -ForegroundColor DarkGray
                    Remove-Item -LiteralPath $saida -Force -ErrorAction SilentlyContinue
                    $falha++
                }
            }
        }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

    Write-Host ''
    Write-Host '============================'
    Write-Host ("Juntados: {0}" -f $ok) -ForegroundColor Green
    Write-Host ("Erros: {0}" -f $falha) -ForegroundColor $(if ($falha -gt 0) { 'Red' } else { 'Green' })
    Write-Host ("Legendas sem video: {0}" -f $semVideo)
    Write-Host '============================'
}

# ------------------------------------------------------------
#  Status
# ------------------------------------------------------------
function Mostrar-Status {
    Write-Host ''
    Write-Host '=== Status dos episodios ===' -ForegroundColor Cyan
    if (-not (Get-Command ffprobe -ErrorAction SilentlyContinue)) {
        Write-Host '[ERRO] ffprobe nao encontrado. Use a opcao 7 do menu.' -ForegroundColor Red
        return
    }
    $pastaLeg = Join-Path $base 'Legendas'
    $ass = @()
    if (Test-Path -LiteralPath $pastaLeg) {
        $ass = @(Get-ChildItem -LiteralPath $pastaLeg -Recurse -File | Where-Object { $_.Extension -eq '.ass' })
    }
    $videos = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' } | Sort-Object Name)

    $ok = 0; $pronto = 0; $sem = 0
    foreach ($v in $videos) {
        $titulos = @(& ffprobe -v error -select_streams s -show_entries stream_tags=title -of csv=p=0 $v.FullName 2>$null)
        $tem    = $titulos -contains 'PT-BR'
        $temAss = @($ass | Where-Object { $v.Name.Contains(' ' + $_.BaseName + ' [') }).Count -gt 0
        if ($tem) {
            $ok++;     $cor = 'Green';  $txt = 'OK (PT-BR embutida)'
        } elseif ($temAss) {
            $pronto++; $cor = 'Yellow'; $txt = 'Falta juntar (.ass encontrada)'
        } else {
            $sem++;    $cor = 'Red';    $txt = 'Sem .ass correspondente'
        }
        Write-Host ("{0,-62} {1}" -f $v.Name, $txt) -ForegroundColor $cor
    }

    $orfas = @($ass | Where-Object {
        $a = $_
        -not ($videos | Where-Object { $_.Name.Contains(' ' + $a.BaseName + ' [') })
    })

    Write-Host ''
    Write-Host ("Com legenda: {0} | Falta juntar: {1} | Sem .ass: {2}" -f $ok, $pronto, $sem)
    Write-Host ("Legendas .ass sem video baixado: {0}" -f $orfas.Count)
    if ($pronto -gt 0) {
        Write-Host 'Dica: use a opcao 2 do menu para juntar os que faltam.' -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------
#  VLC e requisitos
# ------------------------------------------------------------
function Abrir-VLC {
    if (-not (Test-Path -LiteralPath $vlcExe)) {
        Write-Host ''
        Write-Host ("[ERRO] VLC nao encontrado em: " + $vlcExe) -ForegroundColor Red
        Pausar
        return
    }
    Start-Process -FilePath $vlcExe -ArgumentList ('"' + $pastaVideos + '"')
}

function Instalar-Requisitos {
    Write-Host ''
    Write-Host '=== Instalando requisitos ===' -ForegroundColor Cyan
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Host '[ERRO] winget nao encontrado. Atualize o "Instalador de Aplicativo" na Microsoft Store.' -ForegroundColor Red
        return
    }
    winget install --id Gyan.FFmpeg -e --accept-package-agreements --accept-source-agreements
    winget install --id MoritzBunkus.MKVToolNix -e --accept-package-agreements --accept-source-agreements
    winget install --id aria2.aria2 -e --accept-package-agreements --accept-source-agreements
    Write-Host ''
    Write-Host 'Pronto. Feche este programa e abra de novo para o Windows enxergar o ffprobe.' -ForegroundColor Green
}
function Baixar-Episodios {
    param($Itens)
    Write-Host ''
    Write-Host '=== Baixando episodios ===' -ForegroundColor Cyan
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { Write-Host '[ERRO] aria2 nao encontrado. Use Instalar requisitos.' -ForegroundColor Red; return }
    $lista = @($Itens); $n = 0; $ok = 0
    foreach ($it in $lista) {
        $n++
        Write-Host ("[{0}/{1}] {2}" -f $n, $lista.Count, $it.t)
        & $aria "--dir=$pastaVideos" --seed-time=0 --follow-torrent=mem --file-allocation=none --allow-overwrite=true --auto-file-renaming=false --summary-interval=2 --console-log-level=warn $it.u
        if ($LASTEXITCODE -eq 0) { $ok++ } else { Write-Host ("[ERRO] Falhou: " + $it.t) -ForegroundColor Red }
    }
    Write-Host ''
    Write-Host ("Baixados: {0} de {1}. Agora use Episodios novos para juntar as legendas." -f $ok, $n) -ForegroundColor Green
}

function Pausar { }
'@

$Html = @'
<!doctype html><html lang="pt-br"><head><meta charset="utf-8"><title>One Pace Launcher</title><link rel="icon" href="/favicon"><style>
*{box-sizing:border-box;margin:0}body{background:#0d0d0d;color:#f2f2f2;font:14px 'Segoe UI',sans-serif;display:flex;flex-direction:column;height:100vh;overflow:hidden}.wrap{flex:1;display:flex;min-height:0}
aside{width:200px;background:#111;padding:22px 12px;display:flex;flex-direction:column;gap:6px;border-right:1px solid #1c1c1c}
.logo{font:italic 800 26px 'Segoe UI';padding:0 8px}.tag{background:#ff7a1a;color:#000;font-size:10px;font-weight:700;padding:2px 8px;border-radius:3px;align-self:flex-start;margin:4px 8px 20px}
nav button{all:unset;box-sizing:border-box;display:block;width:100%;padding:11px 14px;border-radius:8px;color:#aaa;cursor:pointer;font-weight:600}nav button.on{background:#1d1d1d;color:#fff}nav button:hover{color:#fff}
main{flex:1;display:flex;flex-direction:column;min-width:0}.pages{flex:1;overflow:auto;padding:30px 40px}
h1{font-size:30px}.sub{color:#888;margin:4px 0 22px}
.stats{display:grid;grid-template-columns:repeat(4,1fr);margin-bottom:24px;background:#161616;border-radius:8px;overflow:hidden}
.stat{padding:16px 20px;border-left:3px solid #222}.stat:first-child{border-color:#ff7a1a;background:#2a1a10}
.stat small{color:#888;font-size:11px;letter-spacing:1px;font-weight:700}.stat b{display:block;font-size:34px;margin-top:6px}
.row{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:14px 0;border-top:1px solid #222}.row p{color:#777;font-size:12px;margin-top:3px}
.b{background:#ff7a1a;color:#000;border:0;border-radius:8px;padding:9px 18px;font-weight:700;cursor:pointer}.b.g{background:#222;color:#ddd}.b:disabled{opacity:.4;cursor:default}
input{background:#1a1a1a;border:1px solid #333;color:#fff;border-radius:8px;padding:9px 12px;width:150px}
.ep{display:flex;justify-content:space-between;gap:12px;padding:9px 0;border-top:1px solid #1f1f1f;font-size:13px}
.chip{font-size:11px;font-weight:700;padding:3px 10px;border-radius:99px;white-space:nowrap;height:21px}
.ok{background:#12301c;color:#4ade80}.pend{background:#33290d;color:#facc15}.nosub{background:#341414;color:#f87171}
pre{background:#0a0a0a;border:1px solid #222;border-radius:8px;padding:14px;height:calc(100vh - 215px);overflow:auto;font:12px Consolas,monospace;white-space:pre-wrap}
.play{background:#ff7a1a;color:#000;border:0;border-radius:10px;padding:0 34px;height:50px;font:800 18px 'Segoe UI';letter-spacing:1px;cursor:pointer}.play:hover{background:#ff8d3a}
.bar{height:78px;border-top:1px solid #1c1c1c;display:flex;align-items:center;gap:16px;padding:0 24px;background:#101010}
.prog{flex:1;height:6px;background:#222;border-radius:9px;overflow:hidden}.prog i{display:block;height:100%;width:0;background:#ff7a1a;transition:width .3s}
.dot{width:8px;height:8px;border-radius:50%;background:#555}.dot.run{background:#ff7a1a}.page{display:none}.page.on{display:block}

:root{color-scheme:dark}.nw{background:#12263a;color:#60a5fa}.tools2{display:flex;gap:10px;align-items:center;margin-bottom:14px}#bq{flex:1;width:auto}.chkl{color:#aaa;display:flex;gap:6px;align-items:center}a.b{text-decoration:none;display:inline-block}.ep small{color:#777}.ep input{margin-right:8px}.b.done{background:#12301c;color:#4ade80;opacity:1}.chk{background:#222;color:#aaa}
::-webkit-scrollbar{width:10px;height:10px}::-webkit-scrollbar-track{background:transparent}
::-webkit-scrollbar-thumb{background:#2a2a2a;border-radius:10px;border:2px solid #0d0d0d}::-webkit-scrollbar-thumb:hover{background:#ff7a1a}::-webkit-scrollbar-corner{background:transparent}
</style></head><body><div class="wrap">
<aside><div class="logo">ONE PACE</div><div class="tag">LEGENDAS PT-BR</div><nav>
<button data-p="home" class="on" onclick="go('home')">▶ Início</button><button data-p="eps" onclick="go('eps')">Episódios</button><button data-p="dl" onclick="go('dl')">Baixar</button><button data-p="con" onclick="go('con')">Console</button></nav></aside>
<main><div class="pages">
<div class="page on" id="home"><h1>Início</h1><div class="sub">Legendas, fontes e episódios novos num lugar só.</div>
<div class="stats"><div class="stat"><small>EPISÓDIOS</small><b id="s1">–</b></div><div class="stat"><small>COM PT-BR</small><b id="s2">–</b></div><div class="stat"><small>FALTA JUNTAR</small><b id="s3">–</b></div><div class="stat"><small>FONTES</small><b id="s4">–</b></div></div>
<div class="row"><div>Episódios novos<p>Atualiza as fontes e junta as legendas de todos os episódios.</p></div><button class="b act" onclick="run('tudo')">Executar</button></div>
<div class="row"><div>Juntar legendas<p>Refaz todos os episódios que têm .ass.</p></div><button class="b act" onclick="run('juntar')">Juntar</button></div>
<div class="row"><div>Escolher episódios<p>Abre a janela do Windows para escolher os arquivos.</p></div><button class="b act" onclick="abrir()">Escolher...</button></div>
<div class="row"><div>Atualizar fontes<p>Copia para a pasta Fontes as fontes dos vídeos novos.</p></div><button class="b act" onclick="run('fontes')">Atualizar</button></div>
<div class="row"><div>Instalar requisitos<p id="reqp">FFmpeg, MKVToolNix e aria2, via winget.</p></div><button class="b g" id="reqbtn" onclick="run('req')">Instalar</button></div></div>
<div class="page" id="eps"><h1>Episódios</h1><div class="sub">Verde: já tem PT-BR. Amarelo: falta juntar. Vermelho: sem .ass.</div><div id="list">Carregando...</div></div>
<div class="page" id="dl"><h1>Baixar</h1><div class="sub">Busca os episódios no Nyaa e baixa direto para a pasta dos vídeos.</div>
<div class="tools2"><input id="bq" placeholder="Arco, ex: onigashima" onkeydown="if(event.key=='Enter')buscar()"><label class="chkl"><input type="checkbox" id="bext" checked> Extended</label><button class="b" onclick="buscar()">Buscar</button></div>
<div id="bres"></div>
<div class="row" id="bfoot" style="display:none"><span id="bsel">0 selecionado(s)</span><span><button class="b g" onclick="bmarcar()">Marcar os novos</button> <button class="b" id="bgo" onclick="baixar()">Baixar</button></span></div>
<div class="row"><div>Legendas<p>Baixe a pasta do arco no site e importe aqui o .zip (ou os .ass).</p></div><span><a class="b g" href="https://onepaceptbr.github.io/" target="_blank">Abrir site</a> <button class="b g act" onclick="impLeg()">Importar...</button></span></div></div>
<div class="page" id="con"><h1>Console</h1><div class="sub">Saída das tarefas.</div><pre id="log"></pre></div></div></main></div>
<div class="bar"><span class="dot" id="dot"></span><span id="st">Pronto</span><span id="er" style="color:#f87171;font-size:12px"></span><div class="prog"><i id="pg"></i></div><button class="b g" id="stop" style="display:none" onclick="api('/api/stop')">Parar</button><button class="play" onclick="assistir()">▶ ASSISTIR</button></div>
<script>
const $=s=>document.querySelector(s);let from=0,busy=false,EPS=[],info='',BR=[];const T={ok:'PT-BR embutida',pend:'Falta juntar',nosub:'Sem .ass',chk:'Verificando...'};
async function abrir(){const r=await api('/api/pick');if(!r.names||!r.names.length)return;
const x=await (await fetch('/api/run?a=sel',{method:'POST',body:JSON.stringify({names:r.names.map(p=>p.split('\\').pop())})})).json();if(!x.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}
const C={Red:'#f87171',Green:'#4ade80',Yellow:'#facc15',DarkYellow:'#fbbf24',Cyan:'#22d3ee',DarkGray:'#888'};
function go(p){document.querySelectorAll('.page').forEach(e=>e.classList.toggle('on',e.id==p));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('on',e.dataset.p==p));if(p=='eps')load()}
async function assistir(){const r=await api('/api/vlc');if(!r.ok)alert('VLC não encontrado.')}
async function api(u){return (await fetch(u)).json()}
async function run(a,ep=''){const r=await api('/api/run?a='+a+'&ep='+encodeURIComponent(ep));if(!r.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}
let loading=false;
async function load(){if(loading)return;loading=true;req();try{let d;do{d=await api('/api/episodes');draw(d)}while(d.resto>0)}catch(e){}loading=false}
function draw(d){const e=d.eps||[];EPS=e;$('#s1').textContent=e.length;$('#s2').textContent=e.filter(x=>x.s=='ok').length;$('#s3').textContent=e.filter(x=>x.s=='pend').length;$('#s4').textContent=d.fontes;
$('#list').innerHTML=e.map(x=>`<div class="ep"><span>${x.n.replace(/</g,'&lt;')}</span><span class="chip ${x.s}">${T[x.s]}</span></div>`).join('')}
async function req(){try{const r=await api('/api/req'),ok=r.ffmpeg&&r.mkv&&r.aria,b=$('#reqbtn');b.textContent=ok?'✓ Instalado':'Instalar';b.disabled=ok;b.classList.toggle('done',ok);$('#reqp').textContent=ok?'FFmpeg, MKVToolNix e aria2 encontrados.':'Falta: '+[!r.ffmpeg&&'FFmpeg',!r.mkv&&'MKVToolNix',!r.aria&&'aria2'].filter(Boolean).join(', ')}catch(e){}}
async function buscar(){const q=$('#bq').value.trim();if(!q)return;$('#bres').textContent='Buscando...';$('#bfoot').style.display='none';const r=await api('/api/buscar?q='+encodeURIComponent(q));if(r.erro){$('#bres').textContent='Erro: '+r.erro;return}
BR=r.items.filter(x=>$('#bext').checked||!/Extended/i.test(x.t));const C={ok:['ok','Já tem'],pend:['pend','Versão diferente'],novo:['nw','Novo']};
$('#bres').innerHTML=BR.map((x,i)=>`<label class="ep"><span><input type="checkbox" data-i="${i}" onchange="bcont()">${x.t.replace(/</g,'&lt;')}</span><span><small>${x.sz} · ${x.se} seeds</small> <span class="chip ${C[x.st][0]}">${C[x.st][1]}</span></span></label>`).join('')||'Nada encontrado.';$('#bfoot').style.display=BR.length?'':'none';bcont()}
function bcont(){const n=document.querySelectorAll('#bres input:checked').length;$('#bsel').textContent=n+' selecionado(s)';$('#bgo').disabled=!n}
function bmarcar(){document.querySelectorAll('#bres input').forEach(c=>c.checked=BR[c.dataset.i].st=='novo');bcont()}
async function baixar(){const it=[...document.querySelectorAll('#bres input:checked')].map(c=>({t:BR[c.dataset.i].t,u:BR[c.dataset.i].u}));if(!it.length)return;const x=await (await fetch('/api/baixar',{method:'POST',body:JSON.stringify({items:it})})).json();if(!x.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;info='';go('con')}
async function impLeg(){const r=await api('/api/pick?t=leg');if(!r.names||!r.names.length)return;const x=await (await fetch('/api/importar',{method:'POST',body:JSON.stringify({paths:r.names})})).json();alert(x.n+' item(ns) importado(s) em Legendas.')}
async function tick(){try{const d=await api('/api/log?from='+from);from=d.total;const l=$('#log');for(const t of d.lines){const m=t.match(/Progres+o?:\s*(\d+)%|\((\d+)%\)/);if(m){$('#pg').style.width=(m[1]||m[2])+'%';if(t[0]=='[')info=t.replace(/^\[#\w+\s*/,'').replace(/\]$/,'');continue}
let c='#ccc',x=t;const i=t.indexOf('|');if(i>0&&C[t.slice(0,i)]){c=C[t.slice(0,i)];x=t.slice(i+1)}else if(i==0)x=t.slice(1);const s=document.createElement('div');s.style.color=c;s.textContent=x;l.appendChild(s)}
if(d.lines.length)l.scrollTop=l.scrollHeight;if(busy&&!d.running){load();$('#pg').style.width='0';info=''}busy=d.running;$('#dot').className='dot'+(busy?' run':'');$('#st').textContent=busy?(info||'Trabalhando...'):'Pronto';$('#stop').style.display=busy?'':'none';document.querySelectorAll('.act').forEach(b=>b.disabled=busy)}catch(e){}}
window.onerror=m=>{$('#er').textContent='Erro: '+m};addEventListener('unhandledrejection',e=>{$('#er').textContent='Erro: '+((e.reason&&e.reason.message)||e.reason)});
setInterval(tick,700);setInterval(()=>fetch('/api/ping'),3000);fetch('/api/ping');load();
</script></body></html>
'@

$script:Log = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
$script:Job = $null

$cacheDir = if (Test-Path -LiteralPath (Join-Path $base 'Legendas')) { Join-Path $base 'Legendas' } else { $base }
$cacheFile = Join-Path $cacheDir 'onepace-cache.json'
$script:CachePT = @{}
if (Test-Path -LiteralPath $cacheFile) {
    try { foreach ($pr in (Get-Content -LiteralPath $cacheFile -Raw | ConvertFrom-Json).PSObject.Properties) { $script:CachePT[$pr.Name] = [bool]$pr.Value } } catch {}
}

function Get-Episodios {
    $ass = @(); $pl = Join-Path $base 'Legendas'
    if (Test-Path -LiteralPath $pl) { $ass = @(Get-ChildItem -LiteralPath $pl -Recurse -File | Where-Object { $_.Extension -eq '.ass' }) }
    $r = @(); $novo = @{}; $mudou = $false; $sondados = 0; $resto = 0
    foreach ($v in @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' } | Sort-Object Name)) {
        $k = $v.Name + '|' + $v.Length + '|' + $v.LastWriteTimeUtc.Ticks
        if (-not $script:CachePT.ContainsKey($k)) {
            if ($sondados -ge 4) { $resto++; $r += [pscustomobject]@{ n = $v.Name; s = 'chk' }; continue }
            $sondados++
            $t = @(& ffprobe -v error -select_streams s -show_entries stream_tags=title -of csv=p=0 $v.FullName 2>$null)
            $script:CachePT[$k] = [bool]($t -contains 'PT-BR'); $mudou = $true
        }
        $novo[$k] = $script:CachePT[$k]
        $a = @($ass | Where-Object { $v.Name.Contains(' ' + $_.BaseName + ' [') }).Count -gt 0
        $s = if ($novo[$k]) { 'ok' } elseif ($a) { 'pend' } else { 'nosub' }
        $r += [pscustomobject]@{ n = $v.Name; s = $s }
    }
    if ($mudou -or ($resto -eq 0 -and $novo.Count -ne $script:CachePT.Count)) {
        if ($resto -eq 0) { $script:CachePT = $novo }
        try { $script:CachePT | ConvertTo-Json -Compress | Set-Content -LiteralPath $cacheFile -Encoding UTF8 } catch {}
    }
    $f = 0; $fd = Join-Path $base 'Fontes'
    if (Test-Path -LiteralPath $fd) { $f = @(Get-ChildItem -LiteralPath $fd -File).Count }
    return @{ eps = $r; fontes = $f; resto = $resto }
}

function Update-Path {
    $env:Path = [Environment]::ExpandEnvironmentVariables([Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User'))
}

function Start-Tarefa([string]$Cmd) {
    Update-Path
    if ($script:Job -and -not $script:Job.H.IsCompleted) { return $false }
    $script:Log.Clear()
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('base', $base)
    $rs.SessionStateProxy.SetVariable('pastaVideos', $pastaVideos)
    $rs.SessionStateProxy.SetVariable('Log', $script:Log)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($Funcoes + "`ntry { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}`nSet-Location -LiteralPath `$base`n& { $Cmd } *>&1 | ForEach-Object { [void]`$Log.Add([string]`$_) }")
    $script:Job = @{ PS = $ps; H = $ps.BeginInvoke() }
    return $true
}

function Log-Erro([string]$m) { try { Add-Content -LiteralPath (Join-Path $cacheDir 'onepace-log.txt') -Value ((Get-Date -Format 's') + ' ' + $m) } catch {} }

function Read-Body($ctx) { (New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json }

function Buscar-Nyaa([string]$Termo) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $u = 'https://nyaa.si/?page=rss&c=0_0&f=0&q=' + [uri]::EscapeDataString('one pace ' + $Termo)
    $xml = [xml](Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25).Content
    $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('nyaa', 'https://nyaa.si/xmlns/nyaa')
    $locais = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' } | ForEach-Object { $_.Name })
    $lista = foreach ($i in $xml.rss.channel.item) {
        $t = [string]$i.title
        if (-not $t.StartsWith('[One Pace]')) { continue }
        $id = 0; if ([string]$i.link -match '/download/(\d+)\.torrent') { $id = [int]$matches[1] }
        [pscustomobject]@{
            t = $t; u = [string]$i.link; id = $id
            sz = $i.SelectSingleNode('nyaa:size', $ns).InnerText
            se = $i.SelectSingleNode('nyaa:seeders', $ns).InnerText
            k  = ($t -replace '\[[0-9A-Fa-f]{8}\]', '' -replace '\.mkv$', '')
        }
    }
    $final = foreach ($g in ($lista | Group-Object k)) {
        $x = $g.Group | Sort-Object id -Descending | Select-Object -First 1
        $st = 'novo'
        if ($locais -contains $x.t) { $st = 'ok' }
        elseif (@($locais | Where-Object { ($_ -replace '\[[0-9A-Fa-f]{8}\]', '' -replace '\.mkv$', '') -eq $x.k }).Count) { $st = 'pend' }
        [pscustomobject]@{ t = $x.t; u = $x.u; sz = $x.sz; se = $x.se; k = $x.k; st = $st }
    }
    return @($final | Sort-Object k)
}

function Send($ctx, [string]$text, [string]$type = 'application/json') {
    $b = [Text.Encoding]::UTF8.GetBytes($text)
    $ctx.Response.ContentType = "$type; charset=utf-8"
    $ctx.Response.ContentLength64 = $b.Length
    $ctx.Response.OutputStream.Write($b, 0, $b.Length)
    $ctx.Response.Close()
}

$url = 'http://localhost:47321/'
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($url)
$edge = @('C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', 'C:\Program Files\Microsoft\Edge\Application\msedge.exe') |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
try { $listener.Start() } catch {
    # ja existe uma janela aberta: so abre de novo
    if ($edge) { Start-Process $edge -ArgumentList "--app=$url" } else { Start-Process $url }
    return
}
if ($edge) { Start-Process $edge -ArgumentList "--app=$url", '--window-size=1100,720' } else { Start-Process $url }

$last = Get-Date; $seen = $false
:main while ($true) {
    $t = $listener.GetContextAsync()
    while (-not $t.AsyncWaitHandle.WaitOne(1000)) {
        if ($seen -and ((Get-Date) - $last).TotalSeconds -gt 12) { break main }
    }
    $ctx = $t.Result; $q = $ctx.Request.QueryString; $sw = [Diagnostics.Stopwatch]::StartNew(); $rota = $ctx.Request.Url.AbsolutePath
    try {
        switch ($ctx.Request.Url.AbsolutePath) {
            '/'             { Send $ctx $Html 'text/html' }
            '/favicon' {
                $bytes = $null; $tp = 'image/png'; $ico = Join-Path $base 'icone.ico'
                try {
                    if (Test-Path -LiteralPath $ico) { $bytes = [IO.File]::ReadAllBytes($ico); $tp = 'image/x-icon' }
                    else {
                        $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
                        if ($exe -notmatch 'powershell|pwsh') {
                            Add-Type -AssemblyName System.Drawing
                            $ms = New-Object IO.MemoryStream
                            [System.Drawing.Icon]::ExtractAssociatedIcon($exe).ToBitmap().Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
                            $bytes = $ms.ToArray()
                        }
                    }
                } catch {}
                if ($bytes) { $ctx.Response.ContentType = $tp; $ctx.Response.ContentLength64 = $bytes.Length; $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close() }
                else { $ctx.Response.StatusCode = 404; $ctx.Response.Close() }
            }
            '/api/vlc' {
                $vlc = @('C:\Program Files\VideoLAN\VLC\vlc.exe', 'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
                if ($vlc) { Start-Process -FilePath $vlc -ArgumentList ('"' + $pastaVideos + '"') }
                Send $ctx (@{ ok = [bool]$vlc } | ConvertTo-Json -Compress)
            }
            '/api/pick' {
                $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
                $rs.SessionStateProxy.SetVariable('dir', $pastaVideos)
                $rs.SessionStateProxy.SetVariable('tipo', [string]$q['t'])
                $ps = [powershell]::Create(); $ps.Runspace = $rs
                [void]$ps.AddScript({
                    Add-Type -AssemblyName System.Windows.Forms
                    $f = New-Object System.Windows.Forms.Form; $f.TopMost = $true
                    $d = New-Object System.Windows.Forms.OpenFileDialog
                    $d.Title = 'Escolher episodios'; $d.Multiselect = $true; $d.InitialDirectory = $dir
                    $d.Filter = 'Videos MKV (*.mkv)|*.mkv|Todos os arquivos (*.*)|*.*'
                    if ($tipo -eq 'leg') { $d.Filter = 'Legendas (*.ass;*.zip)|*.ass;*.zip'; $d.InitialDirectory = (Join-Path $env:USERPROFILE 'Downloads') }
                    if ($d.ShowDialog($f) -eq 'OK') { $d.FileNames }
                    $f.Dispose()
                })
                $res = @($ps.Invoke()); $ps.Dispose(); $rs.Close()
                $last = Get-Date
                Send $ctx (@{ names = @($res | ForEach-Object { [string]$_ }) } | ConvertTo-Json -Compress)
            }
            '/api/req' {
                Update-Path
                $mk = (Test-Path -LiteralPath 'C:\Program Files\MKVToolNix\mkvmerge.exe') -or [bool](Get-Command mkvmerge.exe -ErrorAction SilentlyContinue)
                $ff = [bool](Get-Command ffprobe -ErrorAction SilentlyContinue)
                $ar = [bool](Get-Command aria2c.exe -ErrorAction SilentlyContinue)
                Send $ctx (@{ ffmpeg = $ff; mkv = $mk; aria = $ar } | ConvertTo-Json -Compress)
            }
            '/api/buscar' {
                $r = @{ items = @(); erro = '' }
                try { $r.items = @(Buscar-Nyaa ([string]$q['q'])) } catch { $r.erro = $_.Exception.Message }
                Send $ctx ($r | ConvertTo-Json -Depth 4 -Compress)
            }
            '/api/baixar' {
                $b = Read-Body $ctx
                $its = @($b.items | Where-Object { $_.u -like 'https://nyaa.si/download/*' })
                $ok = $false
                if ($its.Count) {
                    $txt = ($its | ForEach-Object { "@{t='" + ($_.t -replace "'", "''") + "';u='" + ($_.u -replace "'", "''") + "'}" }) -join ','
                    $ok = Start-Tarefa ("Baixar-Episodios -Itens @(" + $txt + ")")
                }
                Send $ctx (@{ ok = $ok } | ConvertTo-Json -Compress)
            }
            '/api/importar' {
                $b = Read-Body $ctx; $dest = Join-Path $base 'Legendas'; $n = 0
                foreach ($f in @($b.paths)) {
                    if (-not (Test-Path -LiteralPath $f)) { continue }
                    if ($f -like '*.zip') {
                        Expand-Archive -LiteralPath $f -DestinationPath (Join-Path $dest ([IO.Path]::GetFileNameWithoutExtension($f))) -Force; $n++
                    } elseif ($f -like '*.ass') {
                        $d2 = Join-Path $dest 'Novas'; New-Item -ItemType Directory -Force $d2 | Out-Null
                        Copy-Item -LiteralPath $f -Destination $d2 -Force; $n++
                    }
                }
                Send $ctx (@{ n = $n } | ConvertTo-Json -Compress)
            }
            '/api/ping'     { $seen = $true; $last = Get-Date; Send $ctx '{}' }
            '/api/episodes' { Send $ctx (Get-Episodios | ConvertTo-Json -Depth 4 -Compress) }
            '/api/log' {
                $arr = $script:Log.ToArray(); $from = [int]$q['from']
                $run = [bool]($script:Job -and -not $script:Job.H.IsCompleted)
                Send $ctx (@{ lines = @($arr | Select-Object -Skip $from); total = $arr.Count; running = $run } | ConvertTo-Json -Compress)
            }
            '/api/run' {
                $ep = ([string]$q['ep']) -replace "'", "''"
                $names = @()
                if ($ctx.Request.HttpMethod -eq 'POST') {
                    $body = (New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json
                    $names = @($body.names)
                }
                $cmd = switch ($q['a']) {
                    'tudo'   { 'Atualizar-Fontes; Juntar-Legendas' }
                    'juntar' { "Juntar-Legendas -Padrao '$ep'" }
                    'sel'    { if ($names.Count) { 'Juntar-Legendas -Somente @(' + (($names | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ',') + ')' } else { '' } }
                    'fontes' { 'Atualizar-Fontes' }
                    'req'    { 'Instalar-Requisitos' }
                    'vlc'    { 'Abrir-VLC' }
                    default  { '' }
                }
                $ok = $false; if ($cmd) { $ok = Start-Tarefa $cmd }
                Send $ctx (@{ ok = $ok } | ConvertTo-Json -Compress)
            }
            '/api/stop' {
                if ($script:Job) { try { $script:Job.PS.Stop() } catch {} }
                Get-Process mkvmerge, mkvextract, aria2c -ErrorAction SilentlyContinue | Stop-Process -Force
                Send $ctx '{}'
            }
            default { $ctx.Response.StatusCode = 404; $ctx.Response.Close() }
        }
    } catch { Log-Erro ('ERRO ' + $rota + ' | ' + $_.Exception.Message + ' | ' + $_.ScriptStackTrace); try { $ctx.Response.Abort() } catch {} }
    if ($sw.ElapsedMilliseconds -gt 1500 -and $rota -ne '/api/pick') { Log-Erro ('LENTO ' + $rota + ' ' + $sw.ElapsedMilliseconds + 'ms') }
}
$listener.Stop()
