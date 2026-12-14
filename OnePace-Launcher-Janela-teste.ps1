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
function Get-TorrentFiles([string]$MagnetOuUrl) {
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { throw "aria2 não encontrado" }

    $tmpTorrent = Join-Path $env:TEMP "onepace_torrent_$([guid]::NewGuid()).torrent"
    $tmpDir = Split-Path $tmpTorrent
    $tmpName = Split-Path $tmpTorrent -Leaf

    if ($MagnetOuUrl -like 'magnet:*') {
        Write-Host "Baixando metadados do magnet..." -ForegroundColor Yellow
        $exitCode = & $aria `
            --bt-metadata-only=true `
            --bt-save-metadata=true `
            --bt-metadata-timeout=60 `
            --dir=$tmpDir `
            --out=$tmpName `
            $MagnetOuUrl 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Falha ao baixar metadados do magnet (código $LASTEXITCODE)" }
    } else {
        Write-Host "Baixando arquivo .torrent..." -ForegroundColor Yellow
        $exitCode = & $aria --dir=$tmpDir --out=$tmpName $MagnetOuUrl 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Falha ao baixar .torrent" }
    }

    if (-not (Test-Path -LiteralPath $tmpTorrent)) { throw "Arquivo .torrent não criado" }

    $saida = & $aria -S $tmpTorrent 2>&1
    Remove-Item -LiteralPath $tmpTorrent -Force -ErrorAction SilentlyContinue

    $arquivos = @()
    $parsing = $false
    foreach ($linha in $saida -split "`n") {
        $linha = $linha.Trim()
        if ($linha -eq '===') { $parsing = $true; continue }
        if (-not $parsing -or -not $linha) { continue }
        if ($linha -match '^\d+\|') {
            $partes = $linha -split '\|'
            if ($partes.Count -ge 3) {
                $arquivos += [pscustomobject]@{
                    Index = [int]$partes[0]
                    Path  = $partes[1]
                    Size  = $partes[2]
                    Name  = Split-Path $partes[1] -Leaf
                }
            }
        }
    }
    return $arquivos
}

function Baixar-Episodios {
    param($Itens, [int[]]$SelectFiles = @())
    Write-Host ''
    Write-Host '=== Baixando episodios ===' -ForegroundColor Cyan
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { Write-Host '[ERRO] aria2 nao encontrado. Use Instalar requisitos.' -ForegroundColor Red; return }
    $lista = @($Itens); $n = 0; $ok = 0
    foreach ($it in $lista) {
        $n++
        Write-Host ("[{0}/{1}] {2}" -f $n, $lista.Count, $it.t)
        $args = @("--dir=$pastaVideos", "--seed-time=0", "--follow-torrent=mem", "--file-allocation=none", "--allow-overwrite=true", "--auto-file-renaming=false", "--summary-interval=2", "--console-log-level=warn")
        if ($SelectFiles.Count -gt 0 -and $it.u -like 'magnet:*') {
            $selectArg = ($SelectFiles | Sort-Object | ForEach-Object { "$_" }) -join ','
            $args += "--select-file=$selectArg"
            Write-Host "  Selecionando arquivos: $selectArg" -ForegroundColor Cyan
        }
        $args += $it.u
        & $aria @args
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
nav button{display:flex;align-items:center;gap:11px}nav svg,.play svg{width:18px;height:18px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round;flex:none}
.play{display:flex;align-items:center;gap:8px;white-space:nowrap}.play:disabled{opacity:.4;cursor:default}.play:disabled:hover{background:#ff7a1a}#st{white-space:nowrap;font-weight:600}.dim{color:#777;font-size:12px;white-space:nowrap}
input[type=checkbox]{width:16px;height:16px;padding:0;accent-color:#ff7a1a;flex:none;cursor:pointer}.ep label,label.ep{cursor:pointer}.ep>span:first-child{display:flex;align-items:center}
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:18px;margin-top:10px;align-items:start}
.card{all:unset;box-sizing:border-box;cursor:pointer;background:#161616;border-radius:14px;overflow:hidden;display:flex;flex-direction:column;transition:.18s;box-shadow:0 2px 10px #0006;position:relative}
.card:hover{transform:translateY(-4px);box-shadow:0 8px 22px #000a,0 0 0 2px #ff7a1a}.card:focus-visible{outline:2px solid #ff7a1a}
.cv{background:linear-gradient(160deg,#2a1a10,#141414);display:flex;align-items:center;justify-content:center;font:italic 800 64px 'Segoe UI';color:#ff7a1a44;overflow:hidden}
.cv.ph{aspect-ratio:5/7}.cv.ph::after{content:attr(data-n)}.cv img{width:100%;height:auto;display:block}
.head{display:flex;justify-content:space-between;align-items:flex-start;gap:16px}.hbtn{display:flex;gap:8px;padding-top:6px;flex:none}
.gb{all:unset;box-sizing:border-box;cursor:pointer;display:inline-flex;align-items:center;gap:7px;background:#1a1a1a;border:1px solid #2a2a2a;color:#ccc;border-radius:8px;padding:8px 13px;font-weight:600;font-size:13px}.gb:hover{border-color:#ff7a1a;color:#fff}.gb:disabled{opacity:.4;cursor:default}.gb svg{width:16px;height:16px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
.seg{display:inline-flex;background:#1a1a1a;border:1px solid #2a2a2a;border-radius:8px;overflow:hidden}.seg button{all:unset;cursor:pointer;padding:8px 13px;font-weight:600;font-size:13px;color:#aaa}.seg button+button{border-left:1px solid #2a2a2a}.seg button:hover{background:#242424;color:#fff}
.grp{margin-bottom:4px}.grp>summary{cursor:pointer;list-style:none;display:flex;align-items:center;gap:10px;padding:12px 4px;font-weight:700;font-size:15px;position:sticky;top:0;background:#0d0d0d;z-index:1;border-bottom:1px solid #222}.grp>summary::-webkit-details-marker{display:none}.grp>summary::before{content:'\25B8';color:#ff7a1a;transition:.15s;display:inline-block}.grp[open]>summary::before{transform:rotate(90deg)}.grp small{color:#777;font-weight:600;font-size:12px}
.filt{display:flex;gap:12px;flex-wrap:wrap;align-items:center;margin-bottom:14px}.filt .chips{margin:0}.chip2 b{opacity:.6;margin-left:7px;font-weight:600}
.ct{font-weight:700;font-size:15px;text-align:center;padding:14px 10px}
.cc{position:absolute;top:8px;right:8px;background:#000c;color:#aaa;font-size:11px;font-weight:700;padding:3px 9px;border-radius:99px}.cc.has{background:#12301c;color:#4ade80}
.chips{display:flex;flex-wrap:wrap;gap:8px;margin:2px 0 14px}.chip2{all:unset;cursor:pointer;background:#1c1c1c;color:#ccc;border:1px solid #2a2a2a;border-radius:99px;padding:6px 14px;font-weight:600;font-size:13px}.chip2:hover{border-color:#ff7a1a;color:#fff}.chip2.on{background:#ff7a1a;color:#000;border-color:#ff7a1a}
.atool{position:sticky;top:0;z-index:2;background:#0d0d0d;padding:14px 0;display:flex;gap:10px;align-items:center;flex-wrap:wrap}.atool h2{flex:1;font-size:20px;min-width:120px}
::-webkit-scrollbar{width:10px;height:10px}::-webkit-scrollbar-track{background:transparent}
::-webkit-scrollbar-thumb{background:#2a2a2a;border-radius:10px;border:2px solid #0d0d0d}::-webkit-scrollbar-thumb:hover{background:#ff7a1a}::-webkit-scrollbar-corner{background:transparent}
</style></head><body><div class="wrap">
<aside><div class="logo">ONE PACE</div><div class="tag">LEGENDAS PT-BR</div><nav>
<button data-p="home" class="on" onclick="go('home')"><svg viewBox="0 0 24 24"><path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V21h14V9.5"/><path d="M10 21v-6h4v6"/></svg>Início</button><button data-p="eps" onclick="go('eps')"><svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="2"/><path d="M7 3v18M17 3v18M3 8h4M3 12h4M3 16h4M17 8h4M17 12h4M17 16h4"/></svg>Episódios</button><button data-p="dl" onclick="go('dl')"><svg viewBox="0 0 24 24"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M4 21h16"/></svg>Baixar</button><button data-p="con" onclick="go('con')"><svg viewBox="0 0 24 24"><path d="m4 7 5 5-5 5"/><path d="M12 18h8"/></svg>Console</button></nav></aside>
<main><div class="pages">
<div class="page on" id="home"><h1>Início</h1><div class="sub">Legendas, fontes e episódios novos num lugar só.</div>
<div class="stats"><div class="stat"><small>EPISÓDIOS</small><b id="s1">–</b></div><div class="stat"><small>COM PT-BR</small><b id="s2">–</b></div><div class="stat"><small>FALTA JUNTAR</small><b id="s3">–</b></div><div class="stat"><small>FONTES</small><b id="s4">–</b></div></div>
<div class="row"><div>Episódios novos<p>Atualiza as fontes e junta as legendas de todos os episódios.</p></div><button class="b act" onclick="run('tudo')">Executar</button></div>
<div class="row"><div>Juntar legendas<p>Refaz todos os episódios que têm .ass.</p></div><button class="b act" onclick="run('juntar')">Juntar</button></div>
<div class="row"><div>Escolher episódios<p>Abre a janela do Windows para escolher os arquivos.</p></div><button class="b act" onclick="abrir()">Escolher...</button></div>
<div class="row"><div>Atualizar fontes<p>Copia para a pasta Fontes as fontes dos vídeos novos.</p></div><button class="b act" onclick="run('fontes')">Atualizar</button></div>
<div class="row"><div>Instalar requisitos<p id="reqp">FFmpeg, MKVToolNix e aria2, via winget.</p></div><button class="b g" id="reqbtn" onclick="run('req')">Instalar</button></div></div>
<div class="page" id="eps"><h1>Episódios</h1><div class="sub">Filtre pelo status da legenda de cada episódio.</div><div class="filt"><div class="chips" id="fchips"></div><input id="eq" style="margin-left:auto" placeholder="Buscar episódio..." oninput="drawList()"><button class="gb" onclick="colapsa()" title="Recolher ou expandir todos os arcos">Recolher tudo</button></div><div id="list">Carregando...</div></div>
<div class="page" id="dl"><div class="head"><div><h1>Baixar</h1><div class="sub">Busca os episódios no Nyaa e baixa direto para a pasta dos vídeos.</div></div><div class="hbtn"><a class="gb" href="https://onepaceptbr.github.io/" target="_blank" title="Abrir o site das legendas PT-BR"><svg viewBox="0 0 24 24"><path d="M14 4h6v6"/><path d="M20 4 10 14"/><path d="M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>Legendas</a><button class="gb act" onclick="impLeg()" title="Importar legendas (.zip ou .ass)"><svg viewBox="0 0 24 24"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M12 12v6M9 15h6"/></svg>Importar</button></div></div>
<div id="dcards"><div class="tools2"><input id="bq" style="flex:1;width:auto" placeholder="Ou busque por outro nome..." onkeydown="if(event.key=='Enter')buscarTxt()"><button class="b g" onclick="buscarTxt()">Buscar</button></div><div class="cards" id="cgrid"></div></div>
<div id="dsaga" style="display:none"><div class="atool"><button class="b g" onclick="viewSet('sagas')">← Sagas</button><h2 id="stit"></h2><button class="gb" onclick="sagaTodas()" title="Buscar todos os arcos desta saga de uma vez">Saga inteira</button></div><div class="cards" id="agrid"></div></div>
<div id="darc" style="display:none"><div class="atool"><button class="b g" onclick="voltar()">← Voltar</button><h2 id="atit"></h2><span class="dim" id="bsel"></span><label class="chkl"><input type="checkbox" id="bext" checked onchange="filtra()"> Extended</label><div class="seg" title="Shift+clique marca um intervalo"><button onclick="marcar('novo')">Novos</button><button onclick="marcar('all')">Todos</button><button onclick="marcar('none')">Limpar</button></div></div><div id="bres"></div></div>
</div>
<div class="page" id="con"><h1>Console</h1><div class="sub">Saída das tarefas.</div><pre id="log"></pre></div></div></main></div>
<div class="bar"><span class="dot" id="dot"></span><span id="st">Pronto</span><span class="dim" id="st2"></span><span id="er" style="color:#f87171;font-size:12px"></span><div class="prog"><i id="pg"></i></div><button class="b g" id="stop" style="display:none" onclick="api('/api/stop')">Parar</button><button class="play" id="play">▶ ASSISTIR</button></div>
<script>
const $=s=>document.querySelector(s);let from=0,busy=false,EPS=[],info='',det='',BR=[],ALL=[],SEL=new Set();
let BT=0,CUR=-1,CAPAS={},capasOk=false;
let TORRENT_FILES=[], TORRENT_MAGNET='';
const A=(k,n,q)=>({k,n,q:q||n});
const SAGAS=[
{s:'eastblue',n:'Saga 1 - East Blue',a:[A('1','Romance Dawn'),A('2','Orange Town'),A('3','Syrup Village'),A('4','Gaimon'),A('5','Baratie'),A('6','Arlong Park'),A('6.5',"Buggy's Crew",'Buggy'),A('7','Loguetown')]},
{s:'arabasta',n:'Saga 2 - Alabasta',a:[A('8','Reverse Mountain'),A('9','Whisky Peak'),A('10','Little Garden'),A('11','Drum Island'),A('12','Alabasta','Arabasta|Alabasta')]},
{s:'skypiea',n:'Saga 3 - Skypiea',a:[A('13','Jaya'),A('14','Skypiea')]},
{s:'waterseven',n:'Saga 4 - Water Seven',a:[A('15','Long Ring Long Land'),A('16','Water 7'),A('17','Enies Lobby'),A('18','Post-Enies Lobby')]},
{s:'thrillerbark',n:'Saga 5 - Thriller Bark',a:[A('19','Thriller Bark')]},
{s:'marineford',n:'Saga 6 - Marineford',a:[A('20','Sabaody Archipelago'),A('21','Amazon Lily'),A('22','Impel Down'),A('23','Marineford'),A('24','Post-War')]},
{s:'fishmanisland',n:'Saga 7 - Fishman Island',a:[A('25','Return to Sabaody'),A('26','Fish-Man Island','Fish-Man|Fishman')]},
{s:'dressrosa',n:'Saga 8 - Dressrosa',a:[A('27','Punk Hazard'),A('28','Dressrosa')]},
{s:'wholecake',n:'Saga 9 - Whole Cake Island',a:[A('29','Zou'),A('30','Whole Cake Island'),A('31','Reverie','Levely|Reverie')]},
{s:'wano',n:'Saga 10 - Wano',a:[A('32','Wano'),A('32b','Onigashima')]},
{s:'final',n:'Saga 11 - Final (Egghead)',a:[A('33','Egghead')]}];
let CAPAS_ARC={},ARCDONE=new Set();
const ICO_DL='<svg viewBox="0 0 24 24"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M4 21h16"/></svg>';
function arcCount(q){const re=new RegExp('\\] ('+q.split('|').map(a=>a.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')).join('|')+')[^\\[]*\\[');return EPS.filter(x=>re.test(x.n)).length}
function cards(){$('#cgrid').innerHTML=SAGAS.map((g,i)=>{const c=g.a.reduce((t,x)=>t+arcCount(x.q),0),im=CAPAS[g.s];return `<button class="card" onclick="abrirSaga(${i})"><span class="cv${im?'':' ph'}" data-n="${i+1}">${im?'<img src="'+csrc(im)+'" alt="" referrerpolicy="no-referrer" onerror="semCapa(this)">':''}</span><span class="ct">${g.n}</span><span class="cc${c?' has':''}">${c?c+' no PC':'Nenhum'}</span></button>`}).join('')}
async function capas(){if(capasOk)return;capasOk=true;try{const r=await api('/api/capas');CAPAS=r.m||{};cards()}catch(e){capasOk=false}}
function csrc(v){return /^https?:/i.test(v)?v:'/capa?f='+encodeURIComponent(v)}
function semCapa(i){i.parentNode.classList.add('ph');i.remove()}
function viewSet(v){$('#dcards').style.display=v=='sagas'?'':'none';$('#dsaga').style.display=v=='arcs'?'':'none';$('#darc').style.display=v=='eps'?'':'none';upPlay()}
const lab=x=>'Arco '+x.k.replace(/b$/,'')+' - '+x.n;
function abrirSaga(i){CUR=i;const g=SAGAS[i];if(g.a.length==1){abrirArco(0);return}
$('#stit').textContent=g.n;arcCards();viewSet('arcs');arcCapas(i)}
function arcCards(){const g=SAGAS[CUR];$('#agrid').innerHTML=g.a.map((x,j)=>{const c=arcCount(x.q),im=CAPAS_ARC[x.k];return `<button class="card" onclick="abrirArco(${j})"><span class="cv${im?'':' ph'}" data-n="${x.k.replace(/b$/,'')}">${im?'<img src="'+csrc(im)+'" alt="" referrerpolicy="no-referrer" onerror="semCapa(this)">':''}</span><span class="ct">${lab(x)}</span><span class="cc${c?' has':''}">${c?c+' no PC':'Nenhum'}</span></button>`}).join('')}
async function arcCapas(i){const g=SAGAS[i];if(ARCDONE.has(g.s))return;ARCDONE.add(g.s);try{const r=await api('/api/capas?s='+g.s+'&a='+encodeURIComponent(g.a.map(x=>x.k+'~'+x.n).join('|')));Object.assign(CAPAS_ARC,r.m||{});if(CUR==i)arcCards()}catch(e){ARCDONE.delete(g.s)}}
function abrirArco(j){const g=SAGAS[CUR],x=g.a[j];$('#atit').textContent=g.a.length==1?g.n:lab(x);iniBusca(x.q)}
function sagaTodas(){const g=SAGAS[CUR];$('#atit').textContent=g.n+' (inteira)';iniBusca(g.a.map(x=>x.q).join('|'))}
function iniBusca(q){ALL=[];BR=[];SEL=new Set();BT++;viewSet('eps');bcont();buscar(q)}
function buscarTxt(){const q=$('#bq').value.trim();if(!q)return;CUR=-1;$('#atit').textContent=q;iniBusca(q)}
function voltar(){viewSet(CUR>=0&&SAGAS[CUR].a.length>1?'arcs':'sagas')}
function upPlay(){const b=$('#play');if(!b)return;if($('#dl').classList.contains('on')&&$('#darc').style.display!='none'){const n=BR.filter(x=>SEL.has(x.t)).length;b.innerHTML=ICO_DL+'BAIXAR'+(n?' ('+n+')':'');b.disabled=!n||busy;b.onclick=baixar}else{b.innerHTML='▶ ASSISTIR';b.disabled=false;b.onclick=assistir}}const T={ok:'PT-BR embutida',pend:'Falta juntar',nosub:'Sem .ass',chk:'Verificando...'};
async function abrir(){const r=await api('/api/pick');if(!r.names||!r.names.length)return;
const x=await (await fetch('/api/run?a=sel',{method:'POST',body:JSON.stringify({names:r.names.map(p=>p.split('\\').pop())})})).json();if(!x.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}
const C={Red:'#f87171',Green:'#4ade80',Yellow:'#facc15',DarkYellow:'#fbbf24',Cyan:'#22d3ee',DarkGray:'#888'};
function go(p){document.querySelectorAll('.page').forEach(e=>e.classList.toggle('on',e.id==p));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('on',e.dataset.p==p));if(p=='eps')load();if(p=='dl'){cards();capas()}upPlay()}
async function assistir(){const r=await api('/api/vlc');if(!r.ok)alert('VLC não encontrado.')}
async function api(u){return (await fetch(u)).json()}
async function run(a,ep=''){const r=await api('/api/run?a='+a+'&ep='+encodeURIComponent(ep));if(!r.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}
let loading=false;
async function load(){if(loading)return;loading=true;req();try{let d;do{d=await api('/api/episodes');draw(d)}while(d.resto>0)}catch(e){}loading=false}
function draw(d){const e=d.eps||[];EPS=e;$('#s1').textContent=e.length;$('#s2').textContent=e.filter(x=>x.s=='ok').length;$('#s3').textContent=e.filter(x=>x.s=='pend').length;$('#s4').textContent=d.fontes;cards();
drawList()}
let FILT='all';const FL=[['all','Todos'],['ok','Com PT-BR'],['pend','Falta juntar'],['nosub','Sem .ass']];
function setF(f){FILT=f;drawList()}
function drawList(){const q=($('#eq').value||'').toLowerCase(),cnt=k=>k=='all'?EPS.length:EPS.filter(x=>x.s==k).length;
$('#fchips').innerHTML=FL.map(f=>`<button class="chip2${FILT==f[0]?' on':''}" onclick="setF('${f[0]}')">${f[1]}<b>${cnt(f[0])}</b></button>`).join('');
const l=EPS.filter(x=>(FILT=='all'||x.s==FILT)&&x.n.toLowerCase().includes(q)),G=new Map();
for(const x of l){const a=arcOf(x.n);if(!G.has(a))G.set(a,{ch:1e9,it:[]});const g=G.get(a);g.ch=Math.min(g.ch,chOf(x.n));g.it.push(x)}
GRUPOS=[...G.entries()].sort((a,b)=>a[1].ch-b[1].ch);
$('#list').innerHTML=GRUPOS.map(([a,g])=>{g.it.sort((p,r)=>chOf(p.n)-chOf(r.n)||p.n.localeCompare(r.n));const ok=g.it.filter(x=>x.s=='ok').length;
return `<details class="grp"${FECHADOS.has(a)?'':' open'} ontoggle="tg(this,'${a.replace(/'/g,"\\'")}')"><summary>${a.replace(/</g,'&lt;')} <small>${g.it.length} ep. · ${ok} com PT-BR</small></summary>`+g.it.map(x=>`<div class="ep"><span>${x.n.replace(/</g,'&lt;')}</span><span class="chip ${x.s}">${T[x.s]}</span></div>`).join('')+`</details>`}).join('')||'<span class="dim">Nenhum episódio nesse filtro.</span>';
$('.filt .gb').textContent=GRUPOS.length&&GRUPOS.every(g=>FECHADOS.has(g[0]))?'Expandir tudo':'Recolher tudo'}
let GRUPOS=[],FECHADOS=new Set();
function arcOf(n){const m=n.match(/^\[[^\]]*\]\[[^\]]*\]\s*(.+?)\s+\d+(?:\s+Extended)?\s*\[/);return m?m[1]:'Outros'}
function chOf(n){const m=n.match(/\]\[(\d+)/);return m?+m[1]:1e9}
function tg(d,a){if(d.open)FECHADOS.delete(a);else FECHADOS.add(a);$('.filt .gb').textContent=GRUPOS.length&&GRUPOS.every(g=>FECHADOS.has(g[0]))?'Expandir tudo':'Recolher tudo'}
function colapsa(){const todos=GRUPOS.length&&GRUPOS.every(g=>FECHADOS.has(g[0]));FECHADOS=todos?new Set():new Set(GRUPOS.map(g=>g[0]));drawList()}
async function req(){try{const r=await api('/api/req'),ok=r.ffmpeg&&r.mkv&&r.aria,b=$('#reqbtn');b.textContent=ok?'✓ Instalado':'Instalar';b.disabled=ok;b.classList.toggle('done',ok);$('#reqp').textContent=ok?'FFmpeg, MKVToolNix e aria2 encontrados.':'Falta: '+[!r.ffmpeg&&'FFmpeg',!r.mkv&&'MKVToolNix',!r.aria&&'aria2'].filter(Boolean).join(', ')}catch(e){}}
async function buscar(q){const my=++BT;$('#bres').textContent='Buscando...';ALL=[];BR=[];SEL=new Set();TORRENT_FILES=[];TORRENT_MAGNET='';bcont();let r;try{r=await api('/api/buscar?q='+encodeURIComponent(q))}catch(e){if(my==BT)$('#bres').textContent='Erro: '+e.message;return}
if(my!=BT)return;
if(r.erro){$('#bres').textContent='Erro: '+r.erro;return}
ALL=r.items;

// Detectar pack único (ex: Onigashima Full Batch) - se for 1 item e for magnet ou tiver Onigashima no título
if (ALL.length === 1 && (ALL[0].u.startsWith('magnet:') || /Onigashima/i.test(ALL[0].t))) {
    $('#bres').textContent='Obtendo lista de arquivos do pack...';
    try {
        const tf = await api('/api/torrent-files', {method:'POST', body:JSON.stringify({magnet:ALL[0].u})});
        if (tf.files && tf.files.length) {
            TORRENT_FILES = tf.files;
            TORRENT_MAGNET = ALL[0].u;
            // Converter arquivos do torrent para formato BR
            BR = TORRENT_FILES.map(f => ({
                t: f.Name,
                u: TORRENT_MAGNET,
                sz: f.Size,
                se: '-',
                st: 'novo',
                _torrentIndex: f.Index,
                _isTorrentFile: true
            }));
            render();
            bmarcar();
            return;
        }
    } catch (e) {
        console.error(e);
    }
}

filtra();bmarcar()}
function filtra(){LAST=-1;BR=ALL.filter(x=>$('#bext').checked||!/Extended/i.test(x.t));render()}
function render(){
    const ST={ok:['ok','Já tem'],pend:['pend','Versão diferente'],novo:['nw','Novo']};
    $('#bres').innerHTML=BR.map((x,i)=>{
        const isTorrent = x._isTorrentFile;
        const chip = isTorrent ? '<span class="chip nw">Arquivo do pack</span>' : `<span class="chip ${ST[x.st][0]}">${ST[x.st][1]}</span>`;
        const seeds = isTorrent ? '' : `<small>${x.sz} · ${x.se} seeds</small>`;
        return `<label class="ep"><span><input type="checkbox" ${SEL.has(x.t)?'checked':''} onclick="tog(event,${i})">${x.t.replace(/</g,'&lt;')}</span><span>${seeds} ${chip}</span></label>`;
    }).join('')||'Nada encontrado.';bcont()}
let LAST=-1;
function tog(e,i){const c=e.target.checked;if(e.shiftKey&&LAST>=0){const a=Math.min(LAST,i),z=Math.max(LAST,i);for(let k=a;k<=z;k++){if(c)SEL.add(BR[k].t);else SEL.delete(BR[k].t)}LAST=i;render();return}if(c)SEL.add(BR[i].t);else SEL.delete(BR[i].t);LAST=i;bcont()}
function bcont(){const n=BR.filter(x=>SEL.has(x.t)).length;$('#bsel').textContent=n?n+' selecionado(s)':'';upPlay()}
function marcar(m){SEL=new Set(BR.filter(x=>m=='all'||(m=='novo'&&x.st=='novo')).map(x=>x.t));render()}
function bmarcar(){marcar('novo')}
async function baixar(){
    const selected = BR.filter(x=>SEL.has(x.t));
    if(!selected.length) return;

    const isTorrentPack = selected.some(x=>x._isTorrentFile);
    const items = selected.map(x=>({t:x.t,u:x.u}));

    let selectFiles = [];
    if (isTorrentPack && TORRENT_MAGNET) {
        // Pegar índices dos arquivos do torrent selecionados
        selectFiles = selected.filter(x=>x._isTorrentFile).map(x=>x._torrentIndex);
    }

    const body = {items};
    if (selectFiles.length) body.selectFiles = selectFiles;

    const x=await (await fetch('/api/baixar',{method:'POST',body:JSON.stringify(body)})).json();
    if(!x.ok){alert('Já tem uma tarefa rodando.');return}
    $('#log').textContent='';from=0;info='';go('con')
}
async function impLeg(){const r=await api('/api/pick?t=leg');if(!r.names||!r.names.length)return;const x=await (await fetch('/api/importar',{method:'POST',body:JSON.stringify({paths:r.names})})).json();alert(x.n+' item(ns) importado(s) em Legendas.')}
async function tick(){try{const d=await api('/api/log?from='+from);from=d.total;const l=$('#log');for(const t of d.lines){const m=t.match(/Progres+o?:\s*(\d+)%|\((\d+)%\)/);if(m){const p=m[1]||m[2];$('#pg').style.width=p+'%';if(t[0]=='['){info='Baixando: '+p+'%';const v=t.match(/DL:(\S+)/),e=t.match(/ETA:([^\s\]]+)/);det=(v?v[1]+'/s':'')+(e?' · '+e[1]:'')}else{info='Juntando: '+p+'%';det=''}continue}
let c='#ccc',x=t;const i=t.indexOf('|');if(i>0&&C[t.slice(0,i)]){c=C[t.slice(0,i)];x=t.slice(i+1)}else if(i==0)x=t.slice(1);const s=document.createElement('div');s.style.color=c;s.textContent=x;l.appendChild(s)}
if(d.lines.length)l.scrollTop=l.scrollHeight;if(busy&&!d.running){load();$('#pg').style.width='0';info='';det=''}busy=d.running;$('#dot').className='dot'+(busy?' run':'');$('#st').textContent=busy?(info||'Trabalhando...'):'Pronto';$('#st2').textContent=busy?det:'';upPlay();$('#stop').style.display=busy?'':'none';document.querySelectorAll('.act').forEach(b=>b.disabled=busy)}catch(e){}}
window.onerror=m=>{$('#er').textContent='Erro: '+m};addEventListener('unhandledrejection',e=>{$('#er').textContent='Erro: '+((e.reason&&e.reason.message)||e.reason)});
setInterval(tick,700);setInterval(()=>fetch('/api/ping'),3000);fetch('/api/ping');load();upPlay();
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

    # Termos de busca: para Onigashima, tenta sem "one pace" e com "Paced"
    $termosBusca = @('one pace ' + $Termo)
    if ($Termo -match '(?i)Onigashima') {
        $termosBusca += @($Termo, 'Onigashima Paced', 'Onigashima Paced Full Batch')
    }

    $lista = @()
    foreach ($tb in $termosBusca) {
        $u = 'https://nyaa.si/?page=rss&c=0_0&f=0&q=' + [uri]::EscapeDataString($tb)
        try {
            $xml = [xml](Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25).Content
            $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace('nyaa', 'https://nyaa.si/xmlns/nyaa')
            $locais = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' } | ForEach-Object { $_.Name })
            foreach ($i in $xml.rss.channel.item) {
                $t = [string]$i.title
                if (-not $t.StartsWith('[One Pace]') -and $t -notmatch '(?i)Onigashima') { continue }
                $id = 0; if ([string]$i.link -match '/download/(\d+)\.torrent') { $id = [int]$matches[1] }
                $lista += [pscustomobject]@{
                    t = $t; u = [string]$i.link; id = $id
                    sz = $i.SelectSingleNode('nyaa:size', $ns).InnerText
                    se = $i.SelectSingleNode('nyaa:seeders', $ns).InnerText
                    k  = ($t -replace '\[[0-9A-Fa-f]{8}\]', '' -replace '\.mkv$', '')
                }
            }
        } catch { }
    }
    $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
    $ns.AddNamespace('nyaa', 'https://nyaa.si/xmlns/nyaa')
    $locais = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' } | ForEach-Object { $_.Name })
    $lista = foreach ($i in $xml.rss.channel.item) {
        $t = [string]$i.title
        if (-not $t.StartsWith('[One Pace]') -and $t -notmatch '(?i)Onigashima') { continue }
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

function Buscar-Multi([string]$Termos) {
    $todos = @(); $erro = $null
    foreach ($t in ($Termos -split '\|')) {
        if (-not $t.Trim()) { continue }
        try { $todos += @(Buscar-Nyaa $t.Trim()) } catch { $erro = $_ }
    }
    if ($todos.Count -eq 0 -and $erro) { throw $erro }
    return @($todos | Group-Object t | ForEach-Object { $_.Group[0] } |
        Sort-Object { if ($_.k -match '\]\[(\d+)') { [int]$matches[1] } else { 0 } }, k)
}

$script:SagaSlugs = @('eastblue','arabasta','skypiea','waterseven','thrillerbark','marineford','fishmanisland','dressrosa','wholecake','wano','final')
function Get-CapaLocal([string]$Nome) {
    $dir = Join-Path $base 'Capas'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $f = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.BaseName -eq $Nome }) | Select-Object -First 1
    if ($f) { return $f.Name }
    return $null
}

function Get-Html([Uri]$Url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    return (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20).Content
}

# Capas das sagas: devolve a URL da imagem no proprio site (nada e baixado).
# Se existir um arquivo local em Capas\<saga>.png, ele tem prioridade.
function Get-Capas {
    $slugs = $script:SagaSlugs
    $m = @{}
    foreach ($s in $slugs) { $l = Get-CapaLocal $s; if ($l) { $m[$s] = $l } }
    if ($m.Count -ge $slugs.Count) { return $m }
    try {
        $site = New-Object Uri('https://onepaceptbr.github.io/')
        $html = Get-Html $site
        $achou = @{}
        foreach ($a in [regex]::Matches($html, '(?is)<a\b[^>]*href\s*=\s*["'']([^"'']+)["''][^>]*>(.*?)</a>')) {
            $im = [regex]::Match($a.Groups[2].Value, '(?is)<img\b[^>]*?\bsrc\s*=\s*["'']([^"'']+)["'']')
            if (-not $im.Success) { continue }
            $href = $a.Groups[1].Value.TrimEnd('/')
            foreach ($s in $slugs) { if (-not $achou.ContainsKey($s) -and $href -match ('(^|/)' + $s + '(\.html)?$')) { $achou[$s] = $im.Groups[1].Value } }
        }
        if ($achou.Count -eq 0) {
            $imgs = @([regex]::Matches($html, '(?is)<img\b[^>]*?\bsrc\s*=\s*["'']([^"'']+)["'']') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notmatch 'favicon|logo|icon' })
            $ordem = $null
            if ($imgs.Count -eq 12) { $ordem = @('eastblue','arabasta','skypiea','waterseven','thrillerbark','marineford','fishmanisland','dressrosa','wholecake','specials','wano','final') }
            elseif ($imgs.Count -eq 11) { $ordem = $slugs }
            if ($ordem) { for ($i = 0; $i -lt $ordem.Count; $i++) { $achou[$ordem[$i]] = $imgs[$i] } }
        }
        foreach ($s in $slugs) {
            if (-not $m.ContainsKey($s) -and $achou.ContainsKey($s)) { $m[$s] = (New-Object Uri($site, $achou[$s])).AbsoluteUri }
        }
    } catch { Log-Erro ('CAPAS | ' + $_.Exception.Message) }
    return $m
}

# Capas dos arcos de uma saga: tambem so URLs do site.
function Get-ArcCapas([string]$Slug, [string[]]$Arcos) {
    if ($script:SagaSlugs -notcontains $Slug) { return @{} }
    $pagina = New-Object Uri('https://onepaceptbr.github.io/' + $Slug)
    $m = @{}; $falta = @()
    foreach ($a in $Arcos) {
        $kk, $nome = $a -split '~', 2
        if ($kk -notmatch '^[0-9.]+b?$') { continue }
        $l = Get-CapaLocal ('arco-' + $kk)
        if ($l) { $m[$kk] = $l } else { $falta += ,@($kk, $nome) }
    }
    if ($falta.Count -eq 0) { return $m }
    $achou = @{}
    try {
        $html = Get-Html $pagina
        foreach ($x in [regex]::Matches($html, '(?is)<img\b[^>]*?\bsrc\s*=\s*["'']([^"'']+)["''][^>]*>((?:(?!<img).){0,400}?)<h3[^>]*>(.*?)</h3>')) {
            $tit = [regex]::Replace($x.Groups[3].Value, '<[^>]+>', '').Trim()
            if ($tit -match 'Arco\s+([0-9]+(?:\.[0-9]+)?)') {
                $kk = $matches[1]; if ($tit -match 'Onigashima') { $kk += 'b' }
                if (-not $achou.ContainsKey($kk)) { $achou[$kk] = $x.Groups[1].Value }
            }
        }
    } catch { Log-Erro ('ARCOS ' + $Slug + ' | ' + $_.Exception.Message) }
    foreach ($p in $falta) {
        $kk = $p[0]
        if ($achou.ContainsKey($kk)) { $rel = $achou[$kk] }
        else { $rel = 'Imagens/' + $kk.TrimEnd('b') + ' - ' + $p[1] + '.png' }   # palpite; se nao existir, a janela mostra o numero
        try { $m[$kk] = (New-Object Uri($pagina, $rel)).AbsoluteUri } catch {}
    }
    return $m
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
                try { $r.items = @(Buscar-Multi ([string]$q['q'])) } catch { $r.erro = $_.Exception.Message }
                Send $ctx ($r | ConvertTo-Json -Depth 4 -Compress)
            }
            '/api/torrent-files' {
                $b = Read-Body $ctx
                $magnet = $b.magnet
                if (-not $magnet) { Send $ctx (@{ erro = 'magnet obrigatório' } | ConvertTo-Json -Compress); continue }
                try {
                    $files = Get-TorrentFiles $magnet
                    Send $ctx (@{ files = $files } | ConvertTo-Json -Depth 3 -Compress)
                } catch {
                    Send $ctx (@{ erro = $_.Exception.Message } | ConvertTo-Json -Compress)
                }
            }
            '/api/baixar' {
                $b = Read-Body $ctx
                $its = @($b.items | Where-Object { $_.u -like 'https://nyaa.si/download/*' -or $_.u -like 'magnet:*' })
                $selectFiles = @($b.selectFiles)  # array de índices
                $ok = $false
                if ($its.Count) {
                    $txt = ($its | ForEach-Object { "@{t='" + ($_.t -replace "'", "''") + "';u='" + ($_.u -replace "'", "''") + "'}" }) -join ','
                    $selTxt = ($selectFiles | ForEach-Object { "$_" }) -join ','
                    $cmd = "Baixar-Episodios -Itens @(" + $txt + ")"
                    if ($selTxt) { $cmd += " -SelectFiles @(" + $selTxt + ")" }
                    $ok = Start-Tarefa $cmd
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
            '/api/capas' {
                if ($q['s']) { Send $ctx (@{ m = (Get-ArcCapas ([string]$q['s']) @(([string]$q['a']) -split '\|')) } | ConvertTo-Json -Compress) }
                else { Send $ctx (@{ m = (Get-Capas) } | ConvertTo-Json -Compress) }
            }
            '/capa' {
                $fn = [IO.Path]::GetFileName([string]$q['f']); $pc = Join-Path (Join-Path $base 'Capas') $fn
                if ($fn -and (Test-Path -LiteralPath $pc)) {
                    $bytes = [IO.File]::ReadAllBytes($pc)
                    $ct = switch ([IO.Path]::GetExtension($pc).ToLower()) { '.png' { 'image/png' } '.webp' { 'image/webp' } '.gif' { 'image/gif' } '.svg' { 'image/svg+xml' } default { 'image/jpeg' } }
                    $ctx.Response.ContentType = $ct; $ctx.Response.ContentLength64 = $bytes.Length
                    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close()
                } else { $ctx.Response.StatusCode = 404; $ctx.Response.Close() }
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
    $last = Get-Date
    if ($sw.ElapsedMilliseconds -gt 1500 -and $rota -ne '/api/pick') { Log-Erro ('LENTO ' + $rota + ' ' + $sw.ElapsedMilliseconds + 'ms') }
}
$listener.Stop()
