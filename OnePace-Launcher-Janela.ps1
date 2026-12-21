# One Pace Launcher (janela) - tudo em um arquivo.
# Coloque ao lado dos .mkv (pastas Legendas e Fontes na mesma pasta).
if ($PSScriptRoot) { $base = $PSScriptRoot }
else { $base = Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
Set-Location -LiteralPath $base

# O WinGet nao permite instalar pacotes no escopo do usuario a partir de um
# processo elevado. Se o launcher for aberto como administrador, relanca-o
# pelo Shell do Windows (Explorer) com o token normal do usuario.
try {
    $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identidade)
    $elevado = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($elevado -and $PSCommandPath) {
        $shell = New-Object -ComObject Shell.Application
        $argumentos = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '"'
        $shell.ShellExecute('powershell.exe', $argumentos, $base, 'open', 0)
        exit
    }
} catch {
    # Se nao for possivel relancar, continua; o log do WinGet indicara a falha.
}
# O launcher usa a janela do Edge, entao nao precisa de console. Para nao aparecer nenhuma
# janela (nem na barra de tarefas), o programa se relanca uma vez dentro de um console sem janela
# (conhost --headless). Se isso nao for possivel, apenas esconde o console atual.
# Nunca mexe no terminal do proprio usuario (so age no .exe ou em powershell -File com console exclusivo).
try {
    if (-not ('OP.Janela' -as [type])) {
        Add-Type -Namespace OP -Name Janela -MemberDefinition ('[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); ' +
            '[DllImport("kernel32.dll")] public static extern uint GetConsoleProcessList(uint[] lista, uint n); ' +
            '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);')
    }
    $hCon = [OP.Janela]::GetConsoleWindow()
    if ($hCon -ne [IntPtr]::Zero) {
        $lstCon = New-Object 'uint32[]' 8
        $sozinho = ([OP.Janela]::GetConsoleProcessList($lstCon, 8) -le 1)
        $nomeProc = [Diagnostics.Process]::GetCurrentProcess().ProcessName
        $ehPs = ($nomeProc -match '^(powershell|pwsh|powershell_ise)$')
        $porArquivo = (-not $ehPs) -or ([Environment]::CommandLine -match '(?i)\s-(file|command|f|c|encodedcommand)\s')
        if ($sozinho -and $porArquivo) {
            $feito = $false
            $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
            if ((-not $env:OP_HEADLESS) -and (Test-Path -LiteralPath $conhost)) {
                try {
                    $env:OP_HEADLESS = '1'
                    if ($ehPs) {
                        if ($PSCommandPath) { $argsCh = @('--headless', ($nomeProc + '.exe'), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"')) } else { $argsCh = $null }
                    } else {
                        $argsCh = @('--headless', ('"' + [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName + '"'))
                    }
                    if ($argsCh) {
                        $filho = Start-Process -FilePath $conhost -ArgumentList $argsCh -WindowStyle Hidden -PassThru
                        # Se o novo processo continuar rodando depois de 3s, ele assume e este encerra.
                        if (-not $filho.WaitForExit(3000)) { $feito = $true }
                    }
                } catch {}
            }
            if ($feito) { exit }
            [void][OP.Janela]::ShowWindow($hCon, 0)
        }
    }
} catch {}

# Funcoes comuns (usadas aqui e nas tarefas em segundo plano)
$Comum = @'
function Get-PastaVideos {
    # Destino dos downloads: a pasta Episodios (com ou sem acento), se existir; senao a pasta do programa.
    foreach ($n in @('Episodios', ('Epis' + [char]0xF3 + 'dios'))) {
        $c = Join-Path $base $n
        if (Test-Path -LiteralPath $c -PathType Container) { return $c }
    }
    return $base
}
function Get-Mkvs {
    # Todos os .mkv dentro da pasta do programa, inclusive em subpastas (ate 3 niveis).
    # Ignora pastas de trabalho e downloads ainda em andamento (arquivo .aria2 ao lado).
    $ign = @('Legendas', 'Fontes', 'Capas', 'temp_mux', 'Fontes_tmp')
    $res = New-Object System.Collections.ArrayList
    $pilha = New-Object System.Collections.Stack
    $pilha.Push(@($base, 0))
    while ($pilha.Count -gt 0) {
        $it = $pilha.Pop(); $dir = $it[0]; $prof = $it[1]
        foreach ($i in @(Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue)) {
            if ($i.PSIsContainer) {
                if ($prof -ge 3) { continue }
                if ($ign -contains $i.Name) { continue }
                if (Test-Path -LiteralPath ($i.FullName + '.aria2')) { continue }
                $pilha.Push(@($i.FullName, ($prof + 1)))
            } elseif ($i.Extension -eq '.mkv') {
                if (Test-Path -LiteralPath ($i.FullName + '.aria2')) { continue }
                [void]$res.Add($i)
            }
        }
    }
    return @($res | Sort-Object Name)
}
function Set-Oculto([string]$Caminho, [bool]$Ocultar = $true) {
    try {
        if (-not (Test-Path -LiteralPath $Caminho)) { return }
        $a = [int][IO.File]::GetAttributes($Caminho)
        $h = [int][IO.FileAttributes]::Hidden
        if ($Ocultar) { $n = $a -bor $h } else { $n = $a -band (-bnot $h) }
        if ($n -ne $a) { [IO.File]::SetAttributes($Caminho, [IO.FileAttributes]$n) }
    } catch {}
}
function Extrair-ZipsLegendas {
    # .zip soltos dentro de Legendas sao extraidos numa subpasta de mesmo nome (uma vez so).
    $n = 0; $pl = Join-Path $base 'Legendas'
    if (-not (Test-Path -LiteralPath $pl)) { return 0 }
    foreach ($z in @(Get-ChildItem -LiteralPath $pl -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -eq '.zip' })) {
        $dz = Join-Path $z.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($z.Name))
        if (Test-Path -LiteralPath $dz) { continue }
        try { Expand-Archive -LiteralPath $z.FullName -DestinationPath $dz -Force; $n++ } catch {}
    }
    return $n
}
'@
Invoke-Expression $Comum
$pastaVideos = Get-PastaVideos
# O programa ja cria as pastas Legendas e Fontes (Fontes fica oculta) e extrai .zip de legendas.
foreach ($nomePasta in @('Legendas', 'Fontes')) {
    try { $pp = Join-Path $base $nomePasta; if (-not (Test-Path -LiteralPath $pp)) { New-Item -ItemType Directory -Force -Path $pp | Out-Null } } catch {}
}
Set-Oculto (Join-Path $base 'Fontes') $true
[void](Extrair-ZipsLegendas)

$Funcoes = $Comum + "`n" + @'
function Write-Host {
    [CmdletBinding(PositionalBinding = $false)]
    param([Parameter(Position = 0, ValueFromRemainingArguments = $true)]$Objects, $ForegroundColor, $BackgroundColor, [switch]$NoNewline, $Separator)
    Write-Output ("{0}|{1}" -f $ForegroundColor, ($Objects -join ' '))
}
$mkvDirPadrao = 'C:\Program Files\MKVToolNix'

function Update-Path {
    $sistema = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $usuario = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = [Environment]::ExpandEnvironmentVariables(($sistema + ';' + $usuario))
    if ($env:LOCALAPPDATA) {
        $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
        if ((Test-Path -LiteralPath $links) -and (($env:Path -split ';') -notcontains $links)) { $env:Path += ';' + $links }
    }
}

# Fontes arabes: nao servem para legenda em portugues, nao entram na pasta Fontes
$ignorar = @(
    'A Noor.ttf', 'Aldhabi.ttf', 'Alnaqaaa R.ttf', 'Bahij_Nassim-Bold.ttf',
    'BArabicStyleOP.ttf', 'edilbi-souria.ttf', 'K Farnaz.ttf',
    'KhalidArtbold.TTF', 'rsail.ttf'
)

function Find-Tool {
    param([string]$Nome)

    # Locais comuns: instalacao tradicional, WinGet Links e PATH atualizado.
    $candidatos = @()
    if ($Nome -in @('mkvmerge.exe', 'mkvextract.exe', 'mkvpropedit.exe')) {
        $candidatos += (Join-Path $mkvDirPadrao $Nome)
        $candidatos += (Join-Path 'C:\Program Files (x86)\MKVToolNix' $Nome)
    }
    if ($env:LOCALAPPDATA) {
        $candidatos += (Join-Path $env:LOCALAPPDATA ('Microsoft\WinGet\Links\' + $Nome))
        $pacotes = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $pacotes) {
            $prefixos = switch -Regex ($Nome) {
                '^(ffmpeg|ffprobe)\.exe$' { @('Gyan.FFmpeg') ; break }
                '^aria2c\.exe$' { @('aria2.aria2') ; break }
                '^(mkvmerge|mkvextract|mkvpropedit)\.exe$' { @('MoritzBunkus.MKVToolNix') ; break }
                default { @() }
            }
            foreach ($prefixo in $prefixos) {
                $dirs = @(Get-ChildItem -LiteralPath $pacotes -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like ($prefixo + '*') })
                foreach ($dir in $dirs) {
                    $achado = Get-ChildItem -LiteralPath $dir.FullName -Filter $Nome -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($achado) { $candidatos += $achado.FullName }
                }
            }
        }
    }
    foreach ($p in $candidatos) {
        if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p }
    }
    $c = Get-Command $Nome -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { if ($c.Source) { return $c.Source }; if ($c.Path) { return $c.Path } }
    return $null
}

# ------------------------------------------------------------
#  Fontes
# ------------------------------------------------------------
function Atualizar-Fontes {
    param([string[]]$Somente = @())
    Write-Host ''
    Write-Host '=== Atualizando pasta de fontes ===' -ForegroundColor Cyan
    $mkvmerge   = Find-Tool 'mkvmerge.exe'
    $mkvextract = Find-Tool 'mkvextract.exe'
    if (-not $mkvmerge -or -not $mkvextract) {
        Write-Host '[ERRO] MKVToolNix nao encontrado. Use Instalar requisitos (aba Inicio).' -ForegroundColor Red
        return
    }
    $destino = Join-Path $base 'Fontes'
    $tmp     = Join-Path $base 'Fontes_tmp'
    New-Item -ItemType Directory -Force $destino | Out-Null
    Set-Oculto $destino $true
    New-Item -ItemType Directory -Force $tmp | Out-Null

    $videos = @(Get-Mkvs)
    if ($Somente.Count) { $videos = @($videos | Where-Object { $Somente -contains $_.Name }) }
    $n = 0
    Push-Location $tmp
    foreach ($v in $videos) {
        $n++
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
        Write-Host ("{0} fonte(s) nova(s) adicionada(s)." -f $novas.Count) -ForegroundColor Green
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
        Write-Host '[ERRO] mkvmerge nao encontrado. Use Instalar requisitos (aba Inicio).' -ForegroundColor Red
        return
    }
    if (-not (Get-Command ffprobe -ErrorAction SilentlyContinue)) {
        Write-Host '[ERRO] ffprobe nao encontrado. Use Instalar requisitos (aba Inicio) e abra o programa de novo.' -ForegroundColor Red
        return
    }
    $pastaLeg = Join-Path $base 'Legendas'
    if (-not (Test-Path -LiteralPath $pastaLeg)) {
        # Se nao tem pasta Legendas, verificar se os videos ja tem PT-BR embutida.
        $vidsLeg = @(Get-Mkvs)
        if ($Somente.Count) { $vidsLeg = @($vidsLeg | Where-Object { $Somente -contains $_.Name }) }
        $todosTemPT = $true
        foreach ($vv in $vidsLeg) {
            $subsV = Get-SubsInfo 'ffprobe' $vv.FullName
            if (-not $subsV -or (@($subsV | Where-Object { $_.pt }).Count -eq 0)) { $todosTemPT = $false; break }
        }
        if ($todosTemPT -and $vidsLeg.Count -gt 0) { return }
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

    $nz = Extrair-ZipsLegendas
    if ($nz -gt 0) { Write-Host ("{0} zip(s) de legendas extraido(s)" -f $nz) }
    $legs = @(Get-ChildItem -LiteralPath $pastaLeg -Recurse -File |
        Where-Object { $_.Extension -eq '.ass' -and $_.BaseName -like ($Padrao + '*') } |
        Sort-Object BaseName)
    $videos = @(Get-Mkvs)

    if ($Somente.Count) {
        $videos = @($videos | Where-Object { $Somente -contains $_.Name })
        $legs = @($legs | Where-Object { $b = $_.BaseName; @($videos | Where-Object { $n = $_.Name; $n.Contains(' ' + $b + ' [') -or $n.Contains(' ' + $b + ' - ') -or $n.EndsWith(' ' + $b + '.mkv') }).Count -gt 0 })
    }
    $ok = 0; $falha = 0; $semVideo = 0
    foreach ($leg in $legs) {
        $chave = ' ' + $leg.BaseName + ' ['
        $bn = $leg.BaseName
        $alvos = @($videos | Where-Object { $n = $_.Name; $n.Contains($chave) -or $n.Contains(' ' + $bn + ' - ') -or $n.EndsWith(' ' + $bn + '.mkv') })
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
            $sid = $null
            $infoSubs = Get-SubsInfo 'ffprobe' $v.FullName
            if ($infoSubs) {
                $orig = @($infoSubs | Where-Object { -not $_.pt }) | Select-Object -First 1
                if ($orig) { $sid = $orig.idx }
            } else {
                $sid = & ffprobe -v error -select_streams s:0 -show_entries stream=index -of csv=p=0 $v.FullName 2>$null |
                    Select-Object -First 1
            }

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
#  Requisitos e downloads
# ------------------------------------------------------------
function Test-SubPTBR {
    param($Lang, $Title)
    $l = ([string]$Lang).Trim().ToLower(); $t = ([string]$Title).Trim().ToLower()
    # Portugues de Portugal nao conta
    if ($l -match '^(pt-pt|ptp|pt_pt)$' -or $t -match 'portugal|pt-pt|europe') { return $false }
    if ($l -match '^(pt-br|pt_br|ptb|pob)$') { return $true }
    if ($t -match 'pt-?br|brazil|brasil|portugu') { return $true }
    if ($l -match '^(por|pt)$') { return $true }
    return $false
}

# Retorna $null se o ffprobe falhar; senao, a lista de legendas embutidas (idx, lang, title, pt).
function Get-SubsInfo {
    param([string]$Ffprobe, [string]$Arquivo)
    try {
        $json = (& $Ffprobe -v error -select_streams s -show_entries 'stream=index:stream_tags=language,title:stream_disposition=default' -of json $Arquivo 2>$null) -join ''
        if (-not $json) { return $null }
        $o = $json | ConvertFrom-Json
        $lista = @()
        foreach ($s in @($o.streams)) {
            $lang = ''; $tit = ''
            if ($s.tags) { $lang = [string]$s.tags.language; $tit = [string]$s.tags.title }
            $lista += [pscustomobject]@{ idx = [int]$s.index; lang = $lang; title = $tit; pt = (Test-SubPTBR $lang $tit); padrao = ([int]$s.disposition.default -eq 1) }
        }
        return ,$lista
    } catch { return $null }
}

# Deixa a legenda PT-BR (se o video ja tiver uma) como faixa padrao, sem refazer o video.
function Definir-PadraoPT {
    param([string[]]$Somente = @())
    $mkvpropedit = Find-Tool 'mkvpropedit.exe'
    $ffprobe = Find-Tool 'ffprobe.exe'
    if (-not $mkvpropedit -or -not $ffprobe) {
        Write-Host '[AVISO] mkvpropedit/ffprobe nao encontrados: nao foi possivel ajustar a legenda padrao.' -ForegroundColor Yellow
        return
    }
    $videos = @(Get-Mkvs)
    if ($Somente.Count) { $videos = @($videos | Where-Object { $Somente -contains $_.Name }) }
    foreach ($v in $videos) {
        $r = Get-SubsInfo $ffprobe $v.FullName
        if ($null -eq $r) { continue }
        $subs = @($r)
        if ($subs.Count -eq 0) { continue }
        $alvo = 0
        for ($i = 0; $i -lt $subs.Count; $i++) { if ($subs[$i].pt) { $alvo = $i + 1; break } }
        if ($alvo -eq 0) { continue }
        $padroes = @($subs | Where-Object { $_.padrao }).Count
        if ($subs[$alvo - 1].padrao -and $padroes -eq 1) { continue }
        $a = @($v.FullName)
        for ($i = 1; $i -le $subs.Count; $i++) {
            $flag = 0; if ($i -eq $alvo) { $flag = 1 }
            $a += @('--edit', ('track:s' + $i), '--set', ('flag-default=' + $flag))
        }
        & $mkvpropedit @a | Out-Null
        if ($LASTEXITCODE -lt 2) { Write-Host ('Legenda PT-BR definida como padrao: ' + $v.Name) -ForegroundColor Green }
        else { Write-Host ('[AVISO] Nao consegui ajustar a legenda padrao: ' + $v.Name) -ForegroundColor Yellow }
    }
}

function Test-Elevado {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

# O WinGet recusa pacotes de escopo de usuario em processo elevado
# (erro -1978335107 / 0x8A15007D). Esta funcao roda o winget com o token NORMAL
# do usuario, via tarefa agendada de privilegio limitado. O codigo de saida
# fica em $global:CodigoWingetNE (nao usa return porque Write-Host emite saida).
function Invoke-WingetNaoElevado {
    param([string]$WingetPath, [string]$Id, [string]$Escopo = 'user', [string[]]$Arquivos = @())
    $global:CodigoWingetNE = -1
    $tag = [guid]::NewGuid().ToString('N')
    $log = Join-Path $env:TEMP ('onepace_winget_' + $tag + '.log')
    $bat = Join-Path $env:TEMP ('onepace_winget_' + $tag + '.cmd')
    $tarefa = 'OnePace-Winget-' + $tag
    $escopoArg = ''
    if ($Escopo) { $escopoArg = ' --scope ' + $Escopo }
    $linhas = @(
        '@echo off',
        'chcp 65001 >nul',
        ('"' + $WingetPath + '" install --id ' + $Id + ' -e' + $escopoArg + ' --accept-package-agreements --accept-source-agreements --disable-interactivity > "' + $log + '" 2>&1'),
        ('echo EXITCODE=%errorlevel%>> "' + $log + '"')
    )
    try {
        Set-Content -LiteralPath $bat -Value $linhas -Encoding ASCII
        $usuario = $env:USERDOMAIN + '\' + $env:USERNAME
        $acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "& ''' + $bat + '''"')
        $princ = New-ScheduledTaskPrincipal -UserId $usuario -LogonType Interactive -RunLevel Limited
        Register-ScheduledTask -TaskName $tarefa -Action $acao -Principal $princ -Force | Out-Null
        Start-ScheduledTask -TaskName $tarefa
        $inicio = Get-Date
        $limite = $inicio.AddMinutes(15)
        $pronto = $false
        $impressas = 0
        $progresso = ''
        $ultimoAviso = $inicio
        $ultimaLinha = $inicio
        $achouEm = $null
        while (-not $pronto -and (Get-Date) -lt $limite) {
            Start-Sleep -Seconds 2
            $texto = ''
            try {
                if (Test-Path -LiteralPath $log) {
                    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
                    try {
                        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
                        $texto = $sr.ReadToEnd()
                    } finally { $fs.Dispose() }
                }
            } catch {}
            if ($texto) {
                $todas = [regex]::Split($texto, '\r?\n')
                $completas = $todas.Count - 1
                for ($i = $impressas; $i -lt $completas; $i++) {
                    $l = $todas[$i]
                    if ($l -match '^EXITCODE=(-?\d+)') { $global:CodigoWingetNE = [int]$Matches[1]; $pronto = $true; continue }
                    if ($l -match '[\u2588\u2592]') {
                        $m = [regex]::Matches($l, '\d+(\.\d+)?\s*[KMG]B\s*/\s*\d+(\.\d+)?\s*[KMG]B')
                        if ($m.Count -gt 0) { $progresso = $m[$m.Count - 1].Value }
                        continue
                    }
                    if ($l -match '^[\s\-\\|/]*$') { continue }
                    Write-Host ('  ' + $l)
                    $ultimoAviso = Get-Date
                    $ultimaLinha = Get-Date
                }
                if ($completas -gt $impressas) { $impressas = $completas }
            }
            # Alguns pacotes (ex.: aria2) terminam a instalacao mas o WinGet nao devolve o codigo de saida.
            # Se todos os executaveis ja existem e o log parou de andar, considera concluido.
            if (-not $pronto -and $Arquivos.Count -gt 0 -and ((Get-Date) - $inicio).TotalSeconds -ge 6) {
                $faltaAlgum = (@($Arquivos | Where-Object { -not (Find-Tool $_) }).Count -gt 0)
                if ($faltaAlgum) { $achouEm = $null }
                elseif (-not $achouEm) { $achouEm = Get-Date }
                elseif (((Get-Date) - $achouEm).TotalSeconds -ge 8 -and ((Get-Date) - $ultimaLinha).TotalSeconds -ge 8) {
                    Write-Host '  [OK] O WinGet concluiu a instalacao (executaveis encontrados).' -ForegroundColor Green
                    $global:CodigoWingetNE = 0
                    $pronto = $true
                    Stop-ScheduledTask -TaskName $tarefa -ErrorAction SilentlyContinue
                }
            }
            if (-not $pronto -and ((Get-Date) - $ultimoAviso).TotalSeconds -ge 30) {
                $seg = [int]((Get-Date) - $inicio).TotalSeconds
                $msg = '  ... aguardando o WinGet (' + $seg + 's)'
                if ($progresso) { $msg += ' - ' + $progresso }
                Write-Host $msg
                $ultimoAviso = Get-Date
            }
        }
        if (-not $pronto) {
            Write-Host '[AVISO] O WinGet nao terminou a tempo (15 min). Cancelando a tarefa.' -ForegroundColor Yellow
            Stop-ScheduledTask -TaskName $tarefa -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Host ('[AVISO] Falha ao executar o WinGet sem elevacao: ' + $_.Exception.Message) -ForegroundColor Yellow
    } finally {
        Unregister-ScheduledTask -TaskName $tarefa -Confirm:$false -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $bat, $log -Force -ErrorAction SilentlyContinue
    }
}

function Instalar-Requisitos {
    Write-Host ''
    Write-Host '=== Instalando requisitos ===' -ForegroundColor Cyan
    $wg = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $wg) { $wg = Get-Command winget -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if (-not $wg) {
        Write-Host '[ERRO] winget nao encontrado. Atualize o "Instalador de Aplicativo" na Microsoft Store.' -ForegroundColor Red
        return
    }
    $wingetPath = if ($wg.Source) { $wg.Source } elseif ($wg.Path) { $wg.Path } else { 'winget' }
    $elevado = Test-Elevado
    $pacotes = @(
        @{ Id = 'Gyan.FFmpeg'; Nome = 'FFmpeg'; Arquivos = @('ffmpeg.exe', 'ffprobe.exe') },
        @{ Id = 'MoritzBunkus.MKVToolNix'; Nome = 'MKVToolNix'; Arquivos = @('mkvmerge.exe', 'mkvextract.exe') },
        @{ Id = 'aria2.aria2'; Nome = 'aria2'; Arquivos = @('aria2c.exe') }
    )
    foreach ($pacote in $pacotes) {
        Write-Host ('Instalando/verificando ' + $pacote.Nome + '...') -ForegroundColor Cyan
        Update-Path
        $faltam = @($pacote.Arquivos | Where-Object { -not (Find-Tool $_) })
        if ($faltam.Count -eq 0) {
            Write-Host ('[OK] ' + $pacote.Nome + ' ja esta instalado.') -ForegroundColor Green
            continue
        }
        $codigo = 0
        # FFmpeg e aria2 sao pacotes de escopo de usuario. MKVToolNix usa o escopo padrao.
        $escopoUsuario = ($pacote.Id -in @('Gyan.FFmpeg', 'aria2.aria2'))
        if ($elevado) {
            if ($escopoUsuario) {
                Write-Host '  Executando como administrador: rodando o WinGet sem elevacao...'
                Invoke-WingetNaoElevado $wingetPath $pacote.Id 'user' $pacote.Arquivos
                $codigo = $global:CodigoWingetNE
            } else {
                & $wingetPath install --id $pacote.Id -e --accept-package-agreements --accept-source-agreements
                $codigo = $LASTEXITCODE
                Update-Path
                if (@($pacote.Arquivos | Where-Object { -not (Find-Tool $_) }).Count -gt 0) {
                    Write-Host '  Nova tentativa: rodando o WinGet sem elevacao...'
                    Invoke-WingetNaoElevado $wingetPath $pacote.Id '' $pacote.Arquivos
                    $codigo = $global:CodigoWingetNE
                }
            }
        } else {
            if ($escopoUsuario) {
                & $wingetPath install --id $pacote.Id -e --scope user --accept-package-agreements --accept-source-agreements
            } else {
                & $wingetPath install --id $pacote.Id -e --accept-package-agreements --accept-source-agreements
            }
            $codigo = $LASTEXITCODE
        }
        Update-Path
        $faltam = @($pacote.Arquivos | Where-Object { -not (Find-Tool $_) })
        if ($faltam.Count -eq 0) {
            Write-Host ('[OK] ' + $pacote.Nome + ' encontrado.') -ForegroundColor Green
        } else {
            Write-Host ('[ERRO] ' + $pacote.Nome + ' nao foi localizado apos o Winget (codigo ' + $codigo + '). Faltando: ' + ($faltam -join ', ')) -ForegroundColor Red
        }
    }
    Update-Path
    $ff = Find-Tool 'ffprobe.exe'
    $mk = Find-Tool 'mkvmerge.exe'
    $ar = Find-Tool 'aria2c.exe'
    Write-Host ''
    if ($ff -and $mk -and $ar) {
        Write-Host '[OK] Todos os requisitos foram encontrados. Voce ja pode usar o launcher.' -ForegroundColor Green
    } else {
        Write-Host '[AVISO] A instalacao terminou, mas ainda falta localizar um ou mais executaveis. Confira as mensagens acima e tente novamente.' -ForegroundColor Yellow
    }
}
function Mover-Pack {
    # Torrent de pack cria uma pasta com os episodios dentro: traz os .mkv para a pasta dos videos.
    param([string]$Root = '', [datetime]$Desde = [datetime]::MinValue)
    $ignorarPastas = @('Legendas', 'Fontes', 'Capas', 'temp_mux', 'Fontes_tmp')
    $pastas = @()
    if ($Root) {
        $d = Join-Path $pastaVideos $Root
        if (Test-Path -LiteralPath $d) { $pastas += Get-Item -LiteralPath $d }
    } else {
        $pastas = @(Get-ChildItem -LiteralPath $pastaVideos -Directory | Where-Object { $_.LastWriteTime -ge $Desde -and $ignorarPastas -notcontains $_.Name })
    }
    foreach ($d in $pastas) {
        $movidos = 0
        foreach ($f in @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File | Where-Object { @('.mkv', '.mp4', '.m4v', '.mov', '.avi', '.webm', '.ts', '.wmv', '.flv') -contains $_.Extension.ToLower() })) {
            if ($f.Extension -ne '.mkv') { Converter-Para-Mkv -Origem $f; if ($global:ConvOk) { $movidos++ }; continue }
            $dest = Join-Path $pastaVideos $f.Name
            if (Test-Path -LiteralPath $dest) { Write-Host ("[AVISO] Ja existe, mantido: " + $f.Name) -ForegroundColor DarkYellow; continue }
            [System.IO.File]::Move($f.FullName, $dest); $movidos++
        }
        if ($movidos -gt 0) {
            Write-Host ("Pack: {0} episodio(s) movido(s) da pasta '{1}'" -f $movidos, $d.Name) -ForegroundColor Cyan
            if (@(Get-ChildItem -LiteralPath $d.FullName -Recurse -File).Count -eq 0) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

# Extrai o magnet direto de uma pagina de view do Nyaa (ex.: nyaa.si/view/1966911).
function Extrair-MagnetNyaa([string]$Url) {
    try {
        $html = (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20).Content
        $m = [regex]::Match($html, 'magnet:\?xt=urn:btih:[0-9a-zA-Z]+(&[^"\s<&]+)*')
        if ($m.Success) {
            # A pagina vem com entidades HTML (&amp; etc.); decodifica para o magnet ficar valido.
            return [System.Net.WebUtility]::HtmlDecode($m.Value)
        }
    } catch {}
    return $null
}

# --- Download de episodios escolhidos dentro de um pack ---
# O aria2 baixa por "pieces", e um piece pode cruzar a fronteira entre dois episodios. Por isso, ao escolher so o
# episodio 1, ele grava tambem um pedaco do episodio 2 (documentado no manual do aria2: "os arquivos adjacentes
# ao selecionado tambem podem ser baixados"). O episodio 2 fica na pasta do pack, parcial, e nao pode ir para a
# pasta dos videos. Estas funcoes usam o que o torrent informa (nome e tamanho) para mover so o que foi escolhido.
function Expandir-Indices([string]$S) {
    $r = @()
    foreach ($p in ($S -split ',')) {
        if ($p -match '^\s*(\d+)\s*-\s*(\d+)\s*$') { $r += ([int]$matches[1])..([int]$matches[2]) }
        elseif ($p -match '^\s*(\d+)\s*$') { $r += [int]$matches[1] }
    }
    return $r
}

function Ler-TorrentArquivos([string]$Tf) {
    $r = @(); $cur = $null
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria -or -not $Tf -or -not (Test-Path -LiteralPath $Tf)) { return $r }
    foreach ($ln in @(& $aria -S $Tf 2>$null)) {
        if ($ln -match '^\s*(\d+)\|(.+)$') {
            $cur = [pscustomobject]@{ i = [int]$matches[1]; p = ($matches[2].Trim() -replace '^\./', ''); len = [int64]0 }
            $r += $cur
        } elseif ($cur -and $ln -match '\(([\d,]+)\)') { $cur.len = [int64](($matches[1]) -replace ',', ''); $cur = $null }
    }
    return $r
}

# Videos que um pack pode trazer. O resto do programa so le .mkv, entao os outros formatos viram .mkv (remux, sem reencodar).
$global:ExtVideo = @('.mkv', '.mp4', '.m4v', '.mov', '.avi', '.webm', '.ts', '.wmv', '.flv')
function Converter-Para-Mkv {
    # Resultado em $global:ConvOk. Se nao der para converter, o arquivo e MANTIDO como esta (nunca apagado).
    param($Origem)
    $global:ConvOk = $false
    $dest = Join-Path $pastaVideos ($Origem.BaseName + '.mkv')
    if (Test-Path -LiteralPath $dest) { Write-Host ('    [AVISO] Ja existe, mantido: ' + [IO.Path]::GetFileName($dest)) -ForegroundColor DarkYellow; $global:ConvOk = $true; return }
    $mm = Find-Tool 'mkvmerge.exe'
    if ($mm) {
        & $mm -o $dest $Origem.FullName | Out-Null
        if ($LASTEXITCODE -lt 2 -and (Test-Path -LiteralPath $dest) -and (Get-Item -LiteralPath $dest).Length -gt 0) {
            Remove-Item -LiteralPath $Origem.FullName -Force
            $global:ConvOk = $true; return
        }
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
    }
    $alt = Join-Path $pastaVideos $Origem.Name
    if (-not (Test-Path -LiteralPath $alt)) { [System.IO.File]::Move($Origem.FullName, $alt) }
    Write-Host ('    [AVISO] Nao consegui converter para .mkv; mantido como ' + $Origem.Name) -ForegroundColor Yellow
    $global:ConvOk = $true
}

function Concluir-Pack {
    # Resultado em $global:PackOk (Write-Host emite saida, entao nao da para usar return).
    param([string]$Root, $Esperados)
    $global:PackOk = $false
    $d = Join-Path $pastaVideos $Root
    if (-not $Root -or -not (Test-Path -LiteralPath $d)) { Write-Host '    [ERRO] Pasta do pack nao encontrada.' -ForegroundColor Red; return }
    $todos = @(Get-ChildItem -LiteralPath $d -Recurse -File)
    $mov = 0; $ruim = 0
    foreach ($e in @($Esperados)) {
        $nome = ($e.p -split '/')[-1]
        $f = $todos | Where-Object { $_.Name -eq $nome -and ($e.len -le 0 -or $_.Length -eq $e.len) } | Select-Object -First 1
        if (-not $f -and $e.len -gt 0) { $f = $todos | Where-Object { $_.Length -eq $e.len } | Select-Object -First 1 }   # nome com acento
        if (-not $f) { Write-Host ('    [ERRO] Incompleto ou ausente: ' + $nome) -ForegroundColor Red; $ruim++; continue }
        if ($f.Extension -ne '.mkv') {
            if ($global:ExtVideo -notcontains $f.Extension.ToLower()) { continue }   # extras (nfo, legenda) ficam de fora
            try { Converter-Para-Mkv -Origem $f; if ($global:ConvOk) { $mov++ } else { $ruim++ } } catch { Write-Host ('    [ERRO] Nao consegui mover: ' + $f.Name) -ForegroundColor Red; $ruim++ }
            continue
        }
        $dest = Join-Path $pastaVideos $f.Name
        if (Test-Path -LiteralPath $dest) {
            if ($e.len -le 0 -or (Get-Item -LiteralPath $dest).Length -ge $e.len) { Write-Host ('    [AVISO] Ja existe, mantido: ' + $f.Name) -ForegroundColor DarkYellow; continue }
            Remove-Item -LiteralPath $dest -Force   # copia anterior incompleta (de um download antigo)
        }
        try { [System.IO.File]::Move($f.FullName, $dest); $mov++ } catch { Write-Host ('    [ERRO] Nao consegui mover: ' + $f.Name) -ForegroundColor Red; $ruim++ }
    }
    if ($ruim -eq 0) {
        # o que sobrou na pasta do pack sao pedacos dos episodios vizinhos que nao foram escolhidos
        Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath ($d + '.aria2') -Force -ErrorAction SilentlyContinue   # arquivo de controle do aria2
        $global:PackOk = $true
    }
    Write-Host ('    {0} episodio(s) conferido(s) e movido(s)' -f $mov) -ForegroundColor Cyan
}

function Baixar-Episodios {
    # Itens: t (titulo), u (torrent/magnet), tf (.torrent local, opcional), sel (indices "1,3,5", opcional), root (pasta do pack, opcional)
    param($Itens)
    Write-Host ''
    Write-Host '=== Baixando episodios ===' -ForegroundColor Cyan
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { Write-Host '[ERRO] aria2 nao encontrado. Use Instalar requisitos (aba Inicio).' -ForegroundColor Red; return }
    $lista = @($Itens); $n = 0; $ok = 0; $inicio = (Get-Date).AddSeconds(-5)
    $antes = @(Get-Mkvs | ForEach-Object { $_.Name })
    foreach ($it in $lista) {
        $n++
        $isDefunct = [bool]($it.defunct)
        if ($isDefunct) { Write-Host ("[AVISO] Item marcado como defunct no Nyaa (pode nao ter seeders): {0}" -f $it.t) -ForegroundColor Yellow }
        $selInfo = ''
        if ($it.sel) {
            $qtdSel = ($it.sel -split ',').Count
            $selInfo = " - Selecionado $qtdSel episodio(s)"
        }
        Write-Host ("[{0}/{1}] {2}{3}" -f $n, $lista.Count, $it.t, $selInfo)
        $alvo = $it.u; if ($it.tf) { $alvo = $it.tf }
        # Se for link do Nyaa (view ou download), tentar extrair o magnet direto da
        # pagina de view (mesmo que o uTorrent usa). O .torrent bruto pode nao
        # trazer todos os trackers/seeders.
        if ($alvo -like 'https://nyaa.si/*') {
            $id = 0
            if ($alvo -match 'nyaa\.si/view/(\d+)') { $id = [int]$matches[1] }
            elseif ($alvo -match 'nyaa\.si/download/(\d+)\.torrent') { $id = [int]$matches[1] }
            if ($id -gt 0) {
                $view = 'https://nyaa.si/view/' + $id
                $mag = Extrair-MagnetNyaa $view
                if ($mag) { $alvo = $mag }
            }
        }
        $t0 = Get-Date
        $extra = @(); if ($it.sel) { $extra += ('--select-file=' + $it.sel); $extra += '--bt-remove-unselected-file=true' }
        $saidaAria = New-Object System.Collections.Generic.List[string]
        & $aria "--dir=$pastaVideos" --seed-time=0 --follow-torrent=mem --file-allocation=none --allow-overwrite=true --auto-file-renaming=false --summary-interval=2 --console-log-level=warn --timeout=120 --max-tries=3 --connect-timeout=30 --check-integrity=true @extra $alvo 2>&1 | ForEach-Object { $l = [string]$_; [void]$saidaAria.Add($l); $l }
        $t1 = Get-Date
        $dur = [int](($t1 - $t0).TotalSeconds)
        # Confere o resultado pelo que o torrent diz que deveria existir (nome e tamanho), nao pelo titulo.
        $codigo = $LASTEXITCODE
        $concluiu = ($codigo -eq 0); $detalhe = ''
        if ($concluiu -and $it.tf -and $it.sel) {
            $idx = Expandir-Indices ([string]$it.sel)
            $esp = @(Ler-TorrentArquivos ([string]$it.tf) | Where-Object { $idx -contains $_.i })
            if ($esp.Count -eq 0) { $concluiu = $false; $detalhe = 'nao consegui conferir os arquivos do torrent' }
            else {
                Concluir-Pack -Root ([string]$it.root) -Esperados $esp
                $concluiu = [bool]$global:PackOk
                if (-not $concluiu) { $detalhe = 'episodio incompleto: nada foi movido para a pasta dos videos' }
            }
        } elseif ($concluiu -and ([string]$it.t) -like '*.mkv') {
            $p = Join-Path $pastaVideos ([string]$it.t)
            $novo = @(Get-ChildItem -LiteralPath $pastaVideos -File | Where-Object { $_.Extension -eq '.mkv' -and $_.LastWriteTime -ge $t0.AddSeconds(-2) -and $_.Length -gt 0 })
            if (-not ((Test-Path -LiteralPath $p -PathType Leaf) -and (Get-Item -LiteralPath $p).Length -gt 0) -and $novo.Count -eq 0) { $concluiu = $false; $detalhe = 'arquivo nao gerado ou vazio' }
        } elseif ($concluiu) {
            Mover-Pack -Root ([string]$it.root) -Desde $inicio
        }
        if (-not $concluiu) {
            $saidaAria | ForEach-Object { if ($_ -match '^(gid|====|Status|\(OK\)|Download Results|\*\*\* Download Progress|\[#)') { } else { Write-Host "    $_" } }
            Write-Host ("    saiu com codigo {0} depois de {1}s" -f $codigo, $dur)
            if ($detalhe) { Write-Host ("    [AVISO] {0}" -f $detalhe) -ForegroundColor Yellow }
            Write-Host ("[ERRO] Falhou: " + $it.t) -ForegroundColor Red
        } else {
            Write-Host ("    OK ({0}s)" -f $dur)
            $ok++
        }
    }
    Write-Host ''
    Write-Host ("Baixados: {0} de {1}." -f $ok, $n) -ForegroundColor Green
    if ($ok -gt 0) {
        $novos = @(Get-ChildItem -LiteralPath $pastaVideos -File |
            Where-Object { $_.Extension -eq '.mkv' -and (($antes -notcontains $_.Name) -or $_.LastWriteTime -ge $inicio) } |
            ForEach-Object { $_.Name })
        if ($novos.Count -gt 0) {
            Write-Host ''
            Write-Host ('=== Preparando a legenda PT-BR de ' + $novos.Count + ' episodio(s) baixado(s) ===') -ForegroundColor Cyan
            Atualizar-Fontes -Somente $novos
            Juntar-Legendas -Somente $novos
            Definir-PadraoPT -Somente $novos
        }
    }
}
'@

$Html = @'
<!doctype html><html lang="pt-br"><head><meta charset="utf-8"><title>One Pace — Sua próxima aventura</title><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="description" content="Seu launcher cinematográfico de One Piece com legendas PT-BR."><link rel="icon" href="/favicon"><style>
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
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:18px;margin-top:10px;align-items:stretch}
.card{all:unset;box-sizing:border-box;cursor:pointer;background:#161616;border-radius:14px;overflow:hidden;display:flex;flex-direction:column;transition:.18s;box-shadow:0 2px 10px #0006;position:relative}
.card:hover{transform:translateY(-4px);box-shadow:0 8px 22px #000a,0 0 0 2px #ff7a1a}.card:focus-visible{outline:2px solid #ff7a1a}
.cv{aspect-ratio:5/7;width:100%;position:relative;background:linear-gradient(160deg,#2a1a10,#141414);display:flex;align-items:center;justify-content:center;font:italic 800 64px 'Segoe UI';color:#ff7a1a44;overflow:hidden}
.cv.ph::after{content:attr(data-n)}.cv img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;object-position:center top;display:block}
.head{display:flex;justify-content:space-between;align-items:flex-start;gap:16px}.hbtn{display:flex;gap:8px;padding-top:6px;flex:none}
.gb{all:unset;box-sizing:border-box;cursor:pointer;display:inline-flex;align-items:center;gap:7px;background:#1a1a1a;border:1px solid #2a2a2a;color:#ccc;border-radius:8px;padding:8px 13px;font-weight:600;font-size:13px}.gb:hover{border-color:#ff7a1a;color:#fff}.gb:disabled{opacity:.4;cursor:default}.gb svg{width:16px;height:16px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
.seg{display:inline-flex;background:#1a1a1a;border:1px solid #2a2a2a;border-radius:8px;overflow:hidden}.seg button{all:unset;cursor:pointer;padding:8px 13px;font-weight:600;font-size:13px;color:#aaa}.seg button+button{border-left:1px solid #2a2a2a}.seg button:hover{background:#242424;color:#fff}
.grp{margin-bottom:4px}.grp>summary{cursor:pointer;list-style:none;display:flex;align-items:center;gap:10px;padding:12px 4px;font-weight:700;font-size:15px;position:sticky;top:0;background:#0d0d0d;z-index:1;border-bottom:1px solid #222}.grp>summary::-webkit-details-marker{display:none}.grp>summary::before{content:'\25B8';color:#ff7a1a;transition:.15s;display:inline-block}.grp[open]>summary::before{transform:rotate(90deg)}.grp small{color:#777;font-weight:600;font-size:12px}
.filt{display:flex;gap:12px;flex-wrap:wrap;align-items:center;margin-bottom:14px}.filt .chips{margin:0}.chip2 b{opacity:.6;margin-left:7px;font-weight:600}
.ct{font-weight:700;font-size:15px;line-height:1.25;text-align:center;box-sizing:border-box;height:64px;flex:none;padding:0 10px;overflow:hidden;display:flex;align-items:center;justify-content:center}
.cc{position:absolute;top:8px;right:8px;background:#000c;color:#aaa;font-size:11px;font-weight:700;padding:3px 9px;border-radius:99px}.cc.has{background:#12301c;color:#4ade80}
.chips{display:flex;flex-wrap:wrap;gap:8px;margin:2px 0 14px}.chip2{all:unset;cursor:pointer;background:#1c1c1c;color:#ccc;border:1px solid #2a2a2a;border-radius:99px;padding:6px 14px;font-weight:600;font-size:13px}.chip2:hover{border-color:#ff7a1a;color:#fff}.chip2.on{background:#ff7a1a;color:#000;border-color:#ff7a1a}
.ep{align-items:center}.ep>span:last-child{display:flex;align-items:center;gap:8px;white-space:nowrap}.ep.in{padding-left:26px}.pkh{font-weight:700;border-top:1px solid #333;padding-top:14px;margin-top:6px}.pkh svg{width:16px;height:16px;margin-right:8px;fill:none;stroke:#ff7a1a;stroke-width:2;stroke-linecap:round;stroke-linejoin:round;flex:none}.pkm{padding:8px 26px;color:#777;font-size:12px}
.atool{position:sticky;top:0;z-index:2;background:#0d0d0d;padding:14px 0;display:flex;gap:10px;align-items:center;flex-wrap:wrap}.atool h2{flex:1;font-size:20px;min-width:120px}
::-webkit-scrollbar{width:10px;height:10px}::-webkit-scrollbar-track{background:transparent}
::-webkit-scrollbar-thumb{background:#2a2a2a;border-radius:10px;border:2px solid #0d0d0d}::-webkit-scrollbar-thumb:hover{background:#ff7a1a}::-webkit-scrollbar-corner{background:transparent}
.reqbox{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:16px 20px;margin-bottom:20px;border:1px solid #ff7a1a;border-radius:10px;background:#2a1a10}.reqbox p{color:#d9b08c;font-size:12px;margin-top:3px}
.reqok{color:#4ade80;font-size:12px;font-weight:700;margin:-12px 0 18px}
.note{display:flex;align-items:center;gap:10px;flex-wrap:wrap;color:#888;font-size:12px;padding:12px 0;border-top:1px solid #222}.note span{flex:1;min-width:220px}.note b{color:#ccc}
.ferr{border-top:1px solid #222;margin-top:6px}.ferr summary{cursor:pointer;padding:12px 0;color:#aaa;font-weight:600;font-size:13px;list-style:none}.ferr summary::before{content:'\25B8  ';color:#ff7a1a}.ferr[open] summary::before{content:'\25BE  '}
.chev{font-style:normal;display:inline-block;width:16px;margin:0 6px 0 2px;color:#ff7a1a}.pkh{cursor:pointer}.pkh input{margin-right:8px}

:root{--background:#0b0d10;--surface:#12151a;--surface-raised:#191d23;--border:#252a31;--foreground:#f4f3ef;--muted:#969ba5;--primary:#f5b642;--primary-foreground:#18130a;--success:#61cf9b;--hero-image:url("https://images8.alphacoders.com/137/thumb-1920-1370478.jpeg");--font-ui:'Segoe UI',Arial,sans-serif;color-scheme:dark}
*{box-sizing:border-box}body{font-family:var(--font-ui);background:var(--background);color:var(--foreground);font-size:14px;height:100vh;height:100dvh}button,input,select{font:inherit}button,a,input{ -webkit-tap-highlight-color:transparent}button:focus-visible,a:focus-visible,input:focus-visible,summary:focus-visible,select:focus-visible{outline:2px solid var(--primary);outline-offset:4px}button{transition:background .2s,transform .2s,border-color .2s}button:disabled{cursor:not-allowed!important}aside{width:218px;flex-shrink:0;background:var(--background);padding:32px 18px 20px;border-color:var(--border);gap:0}.brand{display:flex;align-items:center;gap:10px;padding:0 8px 34px}.brandmark{width:37px;height:37px;color:var(--primary)}.brand-copy strong{font-size:22px;font-weight:850;letter-spacing:1.6px;line-height:1}.brand-copy span{display:block;font-size:9px;color:var(--muted);letter-spacing:3.6px;margin-top:6px}.nav-caption{font-size:10px;color:#727985;font-weight:700;letter-spacing:1.8px;margin:0 14px 13px}nav{display:flex;flex-direction:column;gap:7px}nav button{border:1px solid transparent;border-radius:8px;padding:13px 15px;font-size:13px;font-weight:600;color:var(--muted);gap:13px;position:relative}nav button svg{width:19px;height:19px}nav button.on{background:#f5b64212;color:var(--primary);border-color:#f5b64220}nav button.on:before{content:'';position:absolute;left:-19px;top:10px;bottom:10px;width:3px;background:var(--primary);border-radius:2px}nav button:hover{background:var(--surface-raised);color:var(--foreground)}.nav-divider{height:1px;background:var(--border);margin:25px 12px}.sidebar-link{display:flex;align-items:center;gap:12px;padding:12px 15px;color:var(--muted);font-size:12px;text-decoration:none}.sidebar-link:hover{color:var(--primary)}.sidebar-bottom{margin-top:auto}.local-info{border:1px solid var(--border);border-radius:9px;padding:13px;background:var(--surface);display:flex;gap:10px;align-items:center}.local-info i,.connected-dot{height:6px;width:6px;border-radius:50%;background:var(--success);display:inline-block;flex:none}.local-info b{font-size:11px;font-weight:600;display:block}.local-info small{font-size:10px;color:var(--muted);display:block;margin-top:5px}.sidebar-version{font-size:10px;color:#737b87;margin-top:18px;display:flex;justify-content:space-between;padding:0 6px}.topbar{height:78px;flex-shrink:0;padding:0 36px;display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid #ffffff04;background:var(--background);gap:20px}.breadcrumb{font-size:12px;color:var(--muted);display:flex;align-items:center;gap:12px}.breadcrumb b{color:var(--foreground);font-weight:500}.top-actions{display:flex;align-items:center;gap:19px}.global-search{display:flex;align-items:center;background:var(--surface);border:1px solid var(--border);border-radius:7px;padding:0 12px;gap:9px}.global-search svg{color:var(--muted);width:16px;height:16px}.global-search input{border:0;background:transparent;width:237px;font-size:12px;padding:10px 0;outline-offset:0}.global-search kbd{font-size:10px;color:#777d87;border:1px solid var(--border);border-radius:3px;padding:1px 5px}.user-avatar{display:grid;place-items:center;width:32px;height:32px;border:1px solid #f5b64240;border-radius:50%;background:#f5b64218;color:var(--primary);font-size:12px;font-weight:800}.pages{padding:0;scroll-behavior:smooth}.page:not(#home){padding:33px 36px;min-height:100%}h1{font-size:30px;font-weight:700;letter-spacing:-.8px}.sub{color:var(--muted);margin:9px 0 25px;font-size:13px;line-height:1.7}.hero{height:455px;position:relative;isolation:isolate;display:flex;align-items:center;padding:30px 38px;overflow:hidden;background:var(--surface)}.hero-art{position:absolute;inset:0;z-index:-2;width:100%;height:100%;object-fit:cover;object-position:center 44%}.hero:after{content:'';position:absolute;inset:0;z-index:-1;background:linear-gradient(90deg,#0b0d10f5 0%,#0b0d10c2 30%,#0b0d1028 67%,#0b0d1008),linear-gradient(0deg,var(--background),transparent 38%,#0b0d1010)}.hero-content{max-width:470px;padding-bottom:8px}.eyebrow{display:flex;align-items:center;gap:8px;color:var(--primary);font-size:10px;font-weight:700;letter-spacing:2.2px;margin-bottom:23px}.eyebrow:before{content:'';width:20px;height:1px;background:var(--primary)}.hero-wordmark{font-size:33px;font-weight:900;letter-spacing:5px;line-height:1;margin-bottom:15px}.hero-wordmark span{color:var(--primary)}.hero h1{font-size:45px;line-height:1.12;font-weight:750;letter-spacing:-1.8px;margin-bottom:18px}.hero p{font-size:13px;color:#c4c7ca;line-height:1.85;max-width:340px}.hero-meta{display:flex;align-items:center;gap:12px;font-size:10px;color:#d4d4cf;margin:18px 0 24px}.meta-pill{border:1px solid #ffffff35;border-radius:3px;padding:2px 5px;font-size:9px}.hero-meta .star{color:var(--primary)}.hero-actions{display:flex;gap:10px}.b,.play{background:var(--primary);color:var(--primary-foreground);font-weight:700;border-radius:7px;border:1px solid transparent;padding:11px 18px;font-size:12px;display:inline-flex;align-items:center;justify-content:center;gap:9px;letter-spacing:0}.b:hover,.play:hover{background:#ffd07a}.b.g,.gb{background:var(--surface-raised);color:var(--foreground);border:1px solid var(--border);border-radius:7px;font-size:12px;padding:10px 15px}.b.g:hover,.gb:hover{background:#252b33;border-color:#65615a}.hero .b{padding:12px 20px}.hero .b.g{background:#ffffff12;border-color:#ffffff25;backdrop-filter:blur(8px)}.hero-corner{position:absolute;bottom:34px;right:37px;display:flex;gap:8px;align-items:center;font-size:10px;color:#c5c8c7}.hero-corner span{width:21px;height:2px;border-radius:3px;background:var(--primary)}.home-content{padding:4px 36px 30px}.section-head{display:flex;align-items:center;justify-content:space-between;margin:25px 0 17px;gap:16px}.section-head h2{font-size:20px;letter-spacing:-.4px;font-weight:650}.section-head p{font-size:11px;color:var(--muted);margin-top:7px}.section-actions{display:flex;align-items:center;gap:8px}.text-button{all:unset;cursor:pointer;color:var(--muted);font-size:11px;padding:6px}.text-button:hover{color:var(--primary)}.arrow-button{border:1px solid var(--border);background:var(--surface);color:var(--muted);border-radius:5px;width:27px;height:27px;cursor:pointer}.arrow-button:hover{color:var(--primary);border-color:var(--primary)}.saga-shelf{display:flex;gap:15px;overflow-x:auto;scroll-snap-type:x mandatory;padding:3px 2px 12px;scrollbar-width:none}.saga-shelf::-webkit-scrollbar{display:none}.saga-card{all:unset;cursor:pointer;flex:0 0 calc((100% - 60px)/5);min-width:145px;scroll-snap-align:start;display:block;position:relative}.saga-poster{aspect-ratio:2/2.85;border-radius:8px;overflow:hidden;position:relative;background:var(--surface-raised);border:1px solid #ffffff0c}.saga-poster img{width:100%;height:100%;object-fit:cover;transition:transform .35s;display:block}.saga-card:hover img{transform:scale(1.05)}.saga-card:hover .saga-poster{border-color:var(--primary)}.poster-gradient{position:absolute;inset:0;background:linear-gradient(0deg,#080b10e6,transparent 55%)}.poster-tag{position:absolute;top:10px;left:9px;font-size:8px;font-weight:700;letter-spacing:.5px;padding:4px 6px;border-radius:3px;background:#0b0d10c9;backdrop-filter:blur(8px);color:var(--foreground)}.poster-tag.available{color:var(--success)}.poster-label{position:absolute;bottom:14px;left:12px;right:10px;color:var(--foreground);font-size:18px;font-weight:800;line-height:1.2}.saga-name{display:block;font-size:12px;font-weight:600;margin-top:11px}.saga-sub{display:block;font-size:10px;color:var(--muted);margin-top:6px}.stats{margin:20px 0 27px;background:transparent;border:1px solid var(--border);border-radius:9px;gap:0}.stat{padding:17px 21px;border:0;border-right:1px solid var(--border);background:var(--surface)}.stat:last-child{border-right:0}.stat:first-child{background:var(--surface);border-color:var(--border)}.stat small{color:var(--muted);font-size:9px;letter-spacing:1.2px}.stat b{font-size:25px;font-weight:650;margin-top:7px}.stat:first-child b{color:var(--primary)}.stat:nth-child(2) b{color:var(--success)}.plugins{display:grid;grid-template-columns:repeat(3,1fr);gap:12px;margin-bottom:22px}.plugin{background:var(--surface);border:1px solid var(--border);border-radius:9px;padding:17px;display:flex;gap:13px;align-items:center}.plugin-icon{width:37px;height:37px;display:grid;place-items:center;background:var(--surface-raised);border-radius:8px;font-family:monospace;font-size:17px;font-weight:700;color:var(--primary);flex:none}.plugin-copy{flex:1;min-width:0}.plugin-copy b{font-size:12px;font-weight:600}.plugin-copy p{font-size:10px;color:var(--muted);margin-top:5px}.plugin-state{color:var(--muted);font-size:9px;display:flex;align-items:center;gap:5px}.plugin-state.ready{color:var(--success)}.plugin-state i{width:5px;height:5px;background:currentColor;border-radius:50%}.reqok{font-size:11px;margin:0 0 14px;color:var(--success)}.reqbox{background:#f5b6420b;border:1px solid #f5b64240;padding:15px;border-radius:8px;font-size:12px;margin-bottom:20px}.reqbox p{color:var(--muted);font-size:11px}.note{background:var(--surface);border:1px solid var(--border);padding:15px 18px;border-radius:8px;line-height:1.7;color:var(--muted);font-size:11px;margin:10px 0 20px}.note b{color:var(--foreground)}.note .gb{font-size:10px;padding:8px 12px}.ferr{border-color:var(--border);margin-top:17px}.ferr summary{font-size:12px;color:var(--muted)}.ferr summary:before{color:var(--primary)}.row{border-color:var(--border);font-size:12px}.row p{color:var(--muted);font-size:11px}.row .b{font-size:11px}.cards{grid-template-columns:repeat(auto-fill,minmax(165px,1fr));gap:18px}.card{background:var(--surface);border:1px solid var(--border);border-radius:9px;box-shadow:none}.card:hover{box-shadow:0 0 0 1px var(--primary);transform:translateY(-3px)}.cv{aspect-ratio:2/2.8;background:var(--surface-raised)}.cv img{object-position:center}.cv.ph{background-image:var(--hero-image);background-size:cover;background-position:75%}.cv.ph:after{font-size:64px;color:#ffffffb0;text-shadow:0 2px 20px #000}.ct{font-size:12px;height:50px}.cc{font-size:9px;background:#0b0d10dd;color:var(--muted)}.cc.has{background:#122e25;color:var(--success)}.atool{background:var(--background);padding-top:0}.atool h2{font-size:20px}.tools2 input,input{background:var(--surface);border-color:var(--border);color:var(--foreground);font-size:12px;border-radius:7px;padding:11px 13px}input::placeholder{color:#7d8590}input[type=checkbox]{accent-color:var(--primary)}select{padding:9px 10px;border:1px solid var(--border);background:var(--surface);border-radius:6px;font-size:12px}.chip2{background:var(--surface);border-color:var(--border);font-size:11px;padding:7px 12px}.chip2.on{background:var(--primary);border-color:var(--primary);color:var(--primary-foreground)}.chip2:hover{border-color:var(--primary)}.ep{padding:15px 8px;border-color:var(--border);font-size:12px;line-height:1.6;gap:15px}.ep>span:first-child{min-width:0;overflow-wrap:anywhere}.ep small,.pkm{color:var(--muted);font-size:10px}.chip{font-size:9px;height:auto;padding:3px 8px}.ok{color:var(--success);background:#61cf9b16}.pend{color:var(--primary);background:#f5b64216}.nosub{color:#f58e8e;background:#f58e8e14}.nw{background:#70b0e51a;color:#91c9f9}.pkh svg,.chev{color:var(--primary);stroke:var(--primary)}.seg{border-color:var(--border);background:var(--surface);font-size:11px}.seg button{font-size:11px}.seg button+button{border-color:var(--border)}.console-header{display:flex;align-items:center;justify-content:space-between;margin-bottom:14px;gap:15px}.console-heading{display:flex;gap:8px;align-items:center;font-size:11px;color:var(--muted)}.console-heading i{background:var(--success);width:6px;height:6px;border-radius:50%}pre{background:#090b0e;border:1px solid var(--border);border-radius:9px;height:calc(100dvh - 300px);min-height:240px;padding:23px;font:12px/1.9 Consolas,monospace;color:#bec6d2}.console-placeholder{color:#646f7d}.bar{height:68px;flex-shrink:0;border-color:var(--border);background:#101318;padding:0 27px;gap:12px}.bar .dot{background:var(--success);height:6px;width:6px}.bar .dot.run{background:var(--primary)}#st{font-size:11px;font-weight:500}.bar #st2{font-size:10px}.prog{height:3px;background:var(--border);margin:0 17px}.prog i{background:var(--primary)}.play{height:36px;padding:0 21px;font-size:11px;border-radius:6px}.play:disabled:hover{background:var(--primary)}.bar-brand{font-size:9px;color:#747e89;padding-right:13px;letter-spacing:1px}.preview-pill{font-size:9px;letter-spacing:.2px;color:var(--primary);border:1px solid #f5b64230;background:#f5b6420b;padding:5px 8px;border-radius:4px}.empty-panel{padding:40px 20px;border:1px dashed var(--border);border-radius:9px;color:var(--muted);line-height:1.8;text-align:center;font-size:12px}.footer-note{margin-top:25px;display:flex;justify-content:space-between;font-size:9px;color:#747b85;gap:12px}::-webkit-scrollbar{width:5px;height:5px}::-webkit-scrollbar-thumb{background:#353b44;border:0}::-webkit-scrollbar-thumb:hover{background:var(--primary)}
@media(min-width:1550px){.hero{height:520px}.hero h1{font-size:55px}.hero-content{max-width:550px}.hero p{max-width:390px;font-size:14px}.saga-card{flex-basis:calc((100% - 75px)/6)}}
@media(max-width:1000px){aside{width:182px;padding-left:12px;padding-right:12px}.brand-copy strong{font-size:18px}.brandmark{width:31px}.topbar{padding:0 25px}.global-search input{width:155px}.hero{padding:28px;height:430px}.hero h1{font-size:38px}.hero:after{background:linear-gradient(90deg,#0b0d10ed,#0b0d10a0 42%,#0b0d1030),linear-gradient(0deg,var(--background),transparent 45%)}.home-content{padding-left:25px;padding-right:25px}.page:not(#home){padding:28px 25px}.saga-card{flex-basis:calc((100% - 45px)/4)}.plugin{padding:13px;gap:9px}.plugin-state{font-size:0}.plugin-state i{width:6px;height:6px}.stat{padding:15px}.plugin-icon{width:30px;height:30px}.bar-brand{display:none}}
@media(max-width:680px){aside{width:64px;padding:24px 8px 15px}.brand{padding:0 4px 30px}.brandmark{width:36px}.brand-copy,.nav-caption,.sidebar-link,.nav-divider,.sidebar-bottom{display:none}nav button{justify-content:center;font-size:0;padding:14px 8px;gap:0}nav button.on:before{left:-9px}nav button svg{width:21px;height:21px}.topbar{height:64px;padding:0 17px}.breadcrumb{font-size:10px;gap:6px}.top-actions{gap:8px}.global-search{padding:0 8px}.global-search input{width:108px;font-size:10px}.global-search kbd,.user-avatar{display:none}.hero{height:448px;padding:23px}.hero h1{font-size:36px}.hero-wordmark{font-size:27px}.hero p{font-size:12px;max-width:260px}.hero-meta{gap:7px;flex-wrap:wrap}.hero-corner{display:none}.hero-actions{gap:8px}.hero .b{padding:11px 12px;font-size:10px}.eyebrow{font-size:8px}.home-content{padding:0 18px 25px}.section-head h2{font-size:17px}.saga-card{min-width:136px;flex-basis:calc((100% - 15px)/2)}.section-head{gap:8px}.section-actions .text-button{display:none}.stats{grid-template-columns:repeat(2,1fr)}.stat{border-bottom:1px solid var(--border)}.stat:nth-child(2){border-right:0}.stat:nth-child(n+3){border-bottom:0}.stat b{font-size:23px}.stat small{font-size:8px}.plugins{grid-template-columns:1fr}.plugin-state{font-size:9px}.note{padding:12px}.note span{min-width:100%}.footer-note{flex-direction:column;line-height:1.7}.bar{padding:0 12px;gap:8px;height:62px}.bar .prog{margin:0 4px}#st{font-size:10px}.bar #st2{display:none}.play{font-size:10px;padding:0 12px}.page:not(#home){padding:23px 18px}h1{font-size:26px}.sub{font-size:12px}.head{flex-wrap:wrap}.hbtn{padding:0;margin-bottom:15px}.ep{flex-wrap:wrap}.ep>span:last-child{margin-left:auto}.atool{gap:8px}.atool h2{font-size:16px}.cards{grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}.console-header{flex-wrap:wrap}.console-heading{font-size:10px}pre{padding:13px;font-size:10px}.preview-pill{font-size:8px}}
@media(prefers-reduced-motion:reduce){*,*:before,*:after{scroll-behavior:auto!important;transition:none!important}}
/* Keep the brand compact and prevent search controls overflowing narrow windows. */
.brand-copy strong{white-space:nowrap;font-size:20px}.brand-copy span{letter-spacing:2.4px;font-size:8px}.topbar,.top-actions{min-width:0}.global-search{min-width:0}.global-search input{min-width:0}
@media(max-width:1000px){.brand-copy strong{font-size:16px}.brand-copy span{letter-spacing:1.4px}.brand{gap:7px}}
@media(max-width:680px){.topbar{position:relative;gap:8px}.breadcrumb{flex-shrink:0}.top-actions{flex:1;justify-content:flex-end}.global-search{width:140px}.global-search input{width:100%;font-size:9px}.global-search svg{flex-shrink:0}.preview-pill{position:absolute;top:7px;right:14px;border:0;padding:0;background:none;font-size:6px}.global-search{margin-top:7px}.breadcrumb{font-size:9px}.hero-content{min-width:0}.hero h1{font-size:34px}.hero-actions .b{white-space:nowrap}.hero-actions{gap:7px}}
/* Episode workspace — shared visual language for local files and downloads. */
:root{--primary-soft:color-mix(in srgb,var(--primary) 10%,transparent);--primary-line:color-mix(in srgb,var(--primary) 28%,var(--border));--selection:color-mix(in srgb,var(--primary) 6%,var(--surface));--panel-gradient:linear-gradient(120deg,var(--surface-raised),var(--surface));--muted-soft:color-mix(in srgb,var(--muted) 70%,var(--background))}
.brandmark{object-fit:contain;width:40px;height:40px}.global-search input{width:285px}.topbar{border-bottom:1px solid var(--border)}
#eps>h1,#dl h1{font-size:32px}#eps>.sub,#dl .sub{max-width:580px}.head{align-items:center;margin-bottom:12px}.hbtn{padding:0;flex-wrap:wrap}.hbtn .gb{min-height:42px}.hbtn button{background:var(--primary-soft);color:var(--primary);border-color:var(--primary-line)}
.arc-summary{display:flex;align-items:center;gap:20px;padding:26px 28px;background:var(--panel-gradient);border:1px solid var(--border);border-radius:14px;margin:14px 0 20px;position:relative;overflow:hidden}.arc-summary:after{content:'';position:absolute;right:0;top:0;width:180px;height:100%;background:linear-gradient(90deg,transparent,var(--primary-soft));pointer-events:none}.arc-summary-icon{width:66px;height:76px;border:1px solid var(--primary-line);border-radius:10px;display:grid;place-items:center;color:var(--primary);background:var(--primary-soft);font-size:28px;flex:none}.arc-eyebrow{color:var(--primary);font-size:9px;font-weight:750;letter-spacing:2px}.arc-summary h3{font-size:25px;letter-spacing:-.6px;margin:7px 0}.arc-summary p{color:var(--muted);font-size:11px}.arc-summary p span{margin:0 8px;color:var(--border)}.arc-badge{margin-left:auto;border:1px solid var(--border);border-radius:5px;padding:7px 10px;color:var(--muted);font-size:9px;letter-spacing:1px;white-space:nowrap}
#earc .atool,.arc-heading{position:static;background:none;padding:0;margin:0 0 18px;display:flex;align-items:center;gap:14px}#earc .atool h2,.arc-heading h2{font-size:13px;color:var(--muted);font-weight:500;flex:1}.arc-heading .b,#earc .atool .b{padding:8px 12px;font-size:11px;background:transparent}.arc-heading:after{content:'Nyaa / One Pace';color:var(--muted);font-size:10px}
.filt{border-bottom:1px solid var(--border);padding-bottom:16px;margin-bottom:16px}.filt .chips{gap:6px}.chip2{border-radius:7px;padding:10px 15px;font-size:11px;background:transparent}.chip2 b{display:inline-block;padding:2px 6px;border-radius:4px;background:var(--surface-raised);font-size:10px;opacity:1;color:var(--muted)}.chip2.on{background:var(--primary-soft);color:var(--primary);border-color:var(--primary-line)}.chip2.on b{background:var(--primary);color:var(--primary-foreground)}
.download-controls{display:flex;align-items:center;flex-wrap:wrap;gap:20px;border:0;background:transparent;border-radius:0;padding:8px 0 18px;margin-bottom:16px}.download-controls #bsel{order:4;margin-left:auto;color:var(--primary);font-size:11px}.chkl{gap:11px;color:var(--foreground);font-size:12px}.chkl span{display:flex;flex-direction:column;gap:5px}.chkl small{color:var(--muted);font-size:10px}.chkl input{width:19px;height:19px}.quality-control,.selection-controls{display:flex;flex-direction:column;gap:8px}.quality-control>span,.selection-controls>span{color:var(--muted);font-size:8px;letter-spacing:1.1px;font-weight:700}.quality-control select{min-width:165px;border-radius:7px;background:var(--surface-raised);padding:9px 12px}.seg{border-radius:7px;background:var(--surface-raised)}.seg button{font-size:11px;padding:9px 12px;color:var(--foreground)}.seg button:hover{background:var(--primary-soft);color:var(--primary)}.list-caption{display:flex;justify-content:space-between;gap:15px;color:var(--muted);font-size:9px;letter-spacing:1px;margin-bottom:13px}.list-caption span+span{letter-spacing:0;font-size:10px}
#list,#bres{display:flex;flex-direction:column;gap:9px}.ep{background:var(--surface);border:1px solid var(--border);border-radius:10px;padding:14px 18px;gap:16px;min-height:83px;transition:background .2s,border-color .2s}.ep:hover{background:var(--surface-raised);border-color:var(--primary-line)}label.ep:has(input:checked){background:var(--selection);border-color:var(--primary-line)}.ep>span:first-child{display:flex;align-items:center;gap:15px;min-width:0;flex:1}.ep input{margin:0}.episode-number{display:grid!important;place-items:center;flex:none!important;width:46px;height:50px;border-radius:7px;background:var(--surface-raised);color:var(--primary);font-size:19px;font-weight:750;letter-spacing:-.5px}.episode-copy{display:flex!important;flex-direction:column;gap:7px;min-width:0}.episode-copy strong{font-size:12px;font-weight:600;line-height:1.4;color:var(--foreground)}.ep .episode-file{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:100%;font-size:9px;color:var(--muted-soft)}.ep>span:last-child{flex:none;gap:12px}.ep>span:last-child>small{font-size:9px;color:var(--muted)}.ep .chip{border-radius:5px;padding:5px 9px;font-size:9px;white-space:nowrap}.ep.in{margin-left:24px;padding-left:18px}.ep.pkh{margin-top:7px;background:var(--surface-raised)}.pkm{padding:12px 20px}#list>.dim{padding:35px;text-align:center;border:1px dashed var(--border);border-radius:10px;white-space:normal} .card[hidden]{display:none!important}
@media(max-width:1100px){.download-controls{gap:14px}.selection-controls{flex:1}.global-search input{width:220px}.ep>span:last-child{flex-direction:column;align-items:flex-end;gap:7px}.arc-summary{padding:22px}}
@media(max-width:680px){.global-search input{width:100%}.arc-summary{padding:18px;gap:12px}.arc-summary-icon{width:43px;height:58px;font-size:22px}.arc-summary h3{font-size:20px}.arc-badge{display:none}.arc-summary p{font-size:9px}.arc-eyebrow{font-size:8px}.download-controls{padding:8px 0 18px;gap:18px}.quality-control{flex:1}.quality-control select{width:100%;min-width:120px}.selection-controls{width:100%;flex:auto}.seg{display:flex}.seg button{flex:1;text-align:center}.list-caption span+span{display:none}.ep{padding:12px;gap:10px;flex-wrap:nowrap}.ep>span:first-child{gap:9px}.episode-number{width:32px;height:42px;font-size:15px}.episode-copy strong{font-size:11px}.ep .episode-file{white-space:normal;overflow-wrap:anywhere;font-size:8px}.ep>span:last-child{margin-left:0;max-width:85px;white-space:normal}.ep .chip{font-size:8px;white-space:normal;text-align:center}.ep.in{margin-left:10px}.hbtn .gb{font-size:10px;padding:9px}.head{gap:8px}.arc-heading:after{display:none}.filt .chips{gap:5px}.chip2{font-size:10px;padding:8px 9px}}

/* One navigation hierarchy, no duplicated arc heading or filter container. */
.page-title{display:flex;align-items:center;gap:10px}.title-back{display:inline-flex;align-items:center;justify-content:center;width:34px;height:36px;border:0;background:transparent;color:var(--muted);cursor:pointer;border-radius:6px;flex:none}.title-back:hover{color:var(--primary);background:var(--surface-raised)}.title-back[hidden]{display:none}
#earc .atool,.arc-heading,.arc-summary{display:none}#esaga .atool,#dsaga .atool{justify-content:flex-end;margin-bottom:20px;position:static;background:transparent}#esaga .atool>.b,#dsaga .atool>.b,#estit,#stit{display:none}
.topbar .breadcrumb{display:flex;flex-direction:row;flex-wrap:wrap;gap:7px 10px;min-width:0;line-height:1.6}.topbar .breadcrumb button{width:auto;display:inline-flex;background:none;border:0;border-radius:3px;padding:0;color:var(--muted);font-size:inherit;cursor:pointer;font-weight:500}.topbar .breadcrumb button:before{display:none}.topbar .breadcrumb button:hover{color:var(--primary)}.topbar .breadcrumb b{font-size:inherit}.topbar .breadcrumb [aria-current]{color:var(--foreground)}.topbar .breadcrumb>span{opacity:.4}.topbar .top-actions{flex-shrink:0}
@media(max-width:1100px){.topbar .global-search input{width:160px}.topbar{gap:12px}}
@media(max-width:680px){.topbar{height:auto;min-height:88px;padding-top:20px;padding-bottom:10px;align-items:flex-start}.topbar .breadcrumb{font-size:9px;gap:3px 5px;flex:1}.topbar .top-actions{flex:0}.topbar .global-search{width:122px;margin-top:0}.topbar .global-search input{width:100%}.topbar .breadcrumb button{text-align:left}.page-title{gap:5px}.title-back{width:26px}}

/* v1.2.0: progresso, conexão e avisos */
.prog-pill{display:inline-flex;align-items:center;gap:8px;height:40px;padding:0 14px;border-radius:9px;border:1px solid var(--border);background:var(--surface);color:var(--muted);font-size:12px;font-weight:600;cursor:pointer;max-width:260px;white-space:nowrap}
.prog-pill span{overflow:hidden;text-overflow:ellipsis}
.prog-pill:hover{border-color:var(--primary-line);color:var(--foreground)}
.prog-pill.set{border-color:var(--primary-line);color:var(--primary)}
.gb.danger:not(:disabled):hover{border-color:#f87171;color:#f87171}
.gb:disabled{opacity:.45}
.ep.seen{opacity:.55}
.ep.seen:hover{opacity:.95}
.chip.seen{background:rgba(150,155,165,.12);color:var(--muted);border:1px solid var(--border)}
.chip.now{background:var(--primary-soft);color:var(--primary);border:1px solid var(--primary-line)}
.hide-seen #bres .ep.seen{display:none}
#list .ep>.chip{margin-left:auto}
#list .ep>.chip+.chip{margin-left:0}
#list .ep>.row-actions:last-child{margin-left:0}
.row-actions{display:inline-flex;gap:6px;flex-shrink:0}
.row-actions button{width:32px;height:32px;display:inline-grid;place-items:center;border:1px solid var(--border);border-radius:7px;background:transparent;color:var(--muted);cursor:pointer;padding:0}
.row-actions button:hover{color:var(--primary);border-color:var(--primary-line)}
.row-actions .del:hover{color:#f87171;border-color:#f87171}
.offline{display:flex;flex-direction:column;gap:3px;margin:0 0 16px;padding:12px 16px;border:1px solid #f87171;border-radius:10px;background:rgba(248,113,113,.1);font-size:12px}
.offline[hidden]{display:none}
.offline b{color:#f87171;font-size:13px}
.offline span{color:var(--muted);line-height:1.5}
.toast{position:fixed;left:50%;bottom:76px;transform:translateX(-50%);z-index:50;max-width:min(560px,calc(100% - 40px));padding:12px 18px;border-radius:10px;border:1px solid var(--primary-line);background:var(--surface-raised);color:var(--foreground);font-size:12px;box-shadow:0 10px 30px rgba(0,0,0,.45)}
.toast.bad{border-color:#f87171}
.launcher-dialog{background:var(--surface);color:var(--foreground);border:1px solid var(--border);border-radius:12px;padding:28px;max-width:440px;width:calc(100% - 40px);margin:auto}
.launcher-dialog::backdrop{background:rgba(0,0,0,.65)}
.launcher-dialog h2{font-size:20px;margin-bottom:10px}
.launcher-dialog p{font-size:12px;line-height:1.7;color:var(--muted);margin-bottom:16px}
.launcher-dialog label{display:block;font-size:10px;font-weight:700;letter-spacing:1.4px;color:var(--muted);margin-bottom:14px}
.launcher-dialog select,.launcher-dialog input[type=number]{display:block;width:100%;margin-top:7px;height:40px;padding:0 12px;border-radius:8px;border:1px solid var(--border);background:var(--background);color:var(--foreground);font-size:13px;letter-spacing:0}
.launcher-dialog .prog-check{display:flex;align-items:center;gap:9px;font-size:12px;letter-spacing:0;font-weight:500;color:var(--foreground)}
.launcher-dialog .prog-check input{margin:0}
.dialog-actions{display:flex;justify-content:flex-end;gap:10px;margin-top:20px}

/* v1.2.0: cabeçalhos e barra de filtros */
.hbtn [hidden]{display:none!important}
#esaga .atool,#dsaga .atool{display:none}
#eps .head .sub{max-width:580px}
.hbtn .gb.danger:not(:disabled):hover{border-color:#f87171;color:#f87171;background:rgba(248,113,113,.1)}
.hbtn .gb:disabled{opacity:.45}
.download-controls{align-items:flex-end}
.download-controls .quality-control select{height:38px;padding:0 12px}
.download-controls .seg{height:38px}
.download-controls .seg button{height:100%;padding:0 14px}
.download-controls #bpk{height:38px;padding:0 16px;display:inline-flex;align-items:center;justify-content:center}
.download-controls .chkl{align-items:center;min-height:38px}

/* v1.2.0: abaixo de 835px o breadcrumb some (a seta de voltar do título continua navegando) */
@media(max-width:835px){
 .topbar .breadcrumb{display:none}
 .topbar{height:64px;min-height:0;padding-top:0;padding-bottom:0;align-items:center}
 .topbar .top-actions{margin-left:auto}
}
@media(max-width:560px){.prog-pill{max-width:150px}}

</style></head><body><div class="wrap">
<aside><div class="brand"><img class="brandmark" src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAATD0lEQVR4nOWbeXRUVbbGf7fmzCOBIKDIECKgGJDGB7bQypARSOApjSijaYkCAkk7ITSPtApLBWw0zCIN4gQPHmhHwMaAgIJ2AIEEZLJJwIwkqaTm2v1HJSFDhVQi0O+t9611V1Xde84++9tnn33OubUPNEYIsLTfAw8UDh482BYaGroXiHJT7n87BoSFhe0bPHiwPSoq6iqwBAhsrpJ3UFDQ1oyMDCkrK5Oqqir55ptvpEePHj8C4bda45uITr179z7z3XffSVVVlVy7dk2WL18uAQEBmwHDjSqOnjNnjjTE22+/LcAfbo/uNwWz3nvvvUY8pk+fLsDwugVV1Z9aIE6lUj07bNiwRtLCw8MBQm+11jcLiqK0ad++faP7w4cPR6PRpAFJgL7mfpC3t/fm6dOnO7Zt2ybl5eX1rOZ0OiUlJcUKjGiJDoDm1xL5FUicM2eOvaEHlJeXyxdffCFz5swRf3//rUAIWq12ybJlyxq5Sw327Nkjer1+P6D2sHEVLvLKLaPXPHQ+Pj5HDhw40CSv9957T/QGw1KioqIKGvZ6XeTl5UlMTEwZ/7diwIz4+PiKq1evNsnLaDRK3379ihgyZIjdarU2WVBEpLCwUEaMGGEBkv/dzDzAjLi4OGtxcfENOVmtVhkyZIiNsLCwr48cOVLv4YEDB6SgoKDevYKCAomOjjZzUz1BBYqnI8sjzIyPj7c1JH/lyhXZvXt3vXsHDx6U6jUOA3r37p377rvvytatW2X27OfF19f3SHx8vKmhoMLCwhojPNNy3R42QNd7oO3jKu/QV7306j+FtgnMaBMWstbPR/tnrVfAArTh0+Cu30BX/xaGEDXwvDvy1d5bqdfrs1JSUuybNm2St956S+65554fgb41AjoBsxRFWQQkAl7AjLi4+Eau1LLhoALu7o3O/5Uu4fojiX3VlfNHqmXjNJXsnY189zJy9BUkKxX5dLpKFv+nSiYOVJnv76y74OPjtRruiIUBXh4Y4E9xcXHSUNc6XpsM6IAY4JXq3+08sewMd1YtKCiQ6JjYGxhBAdr29/bz+yz+fk3l5mmKXFmMODMQWVd9rUFkdfW1BpG1iKxHZBVSvhTZl4rMGKp23NXW8A/wmwwj9O7bIjk+IcHiTsebFbdmxse794SY2Fhr4wbuaYfW9+34+zWmr+YijpXV5FYhshKRDA+uldeNcuE15JU4lbRvo8+C9o80JJ+QMNKtbjc7XjVhhAKJjom1Ak+7ev2O33QO0/2w+knEnlFN3FPSTV2rXXKyX0Vi7tWYUPm/RNfn9MA0F/mipoaoR3GqJZFmdlxc3OINGzaog4ODa28WFRUxdeo0y/Ydu7cM7GYZ8e44e9t77wRsgLRAenPQgMkCC3epeP1v2oNxsdFRGz9YbwgMDKwtUlhYyFOTJtm/2LVrHvC6J2JVzRepxVs7d+5MmTRpkq2kpLj2ZmhoKA//brh+aKT5qY+n2dve2xGwcnPJA9jBSwuvjXbyxkjLfxj0aoNaq6t9XFRUxFMTJ9m+2LXrWVBex8PObYkBAFbu2LHjuUmTpthKSkoA2L4zky/ff5ENEx20D3IpesvgdF1psdDb/Bmpc+YCUFxczJMTJ9q++HzXc8DKaut71AWtXa8nj05MWv787Lm6hXOeYOnwc/TsxK0lXxeKq6npf1VoPzSdY9nfm/9762ezgJWtENVaqJ4OCvL7y9rHyrSj++Ny+4ZS6342vFf3e92+Ejef7p6roagchi5Dsn9WvQjON1rDwpMtq4JbdzJcSupZxuh+gAPXGwWV67vVBmYnmK1QaoZyE1SZwWQFi9313OEAZ7VURQG1AloN6LRg0IK3AXy9IMgAPnrQq8FLDUrNsHdAaDCkJ6CMXaW7u8pqca+mB+RagbFencN3fvPVTNP9bQLh5yI4exUu/QL5RXCtBExlYK8EjQ20DtA5QSuuSyWuhmsCkAiIAk4FHApYFbCqwKaATQN4gZc/+ARBWAh0agNdwuHuNhDqA+PXqs1bDgcPgMJjt8cA6rZxw3sV7XjkLody9hSoCiHYAgF2CAB8VK4eVSkukkp1S4Kr16tjWT2ocHlCTXmlujPr1jE7odwJZRoo0kKVL7TpBiY9ZBzwWmM1mae11AtaYQAFtVq3ebDKMq6Pw7VpsABlAuWARQXmmt5TV/ckrp5Vqjd/isrFuF4IcII4wekAxenyEo2ATkDrdHmQzgkGJ/gDQSrwweU9lzSwy6kpLOj0QC/OHyq4yQaYr4G1/uC4Byp7obV091c7nrlbazd4+UFQAAT7Q4g/BPtCsB8Ee0OQFwR4g78B/HTgpQGdGtTq6p5uMAE7nS4yDifY7GCyg9EKZdUxpMQEJZVQaoRiIxSXQ0k5FJeB0wj5ZoXLDt0n2LV/B9+TEHgSflsOq22uAXbd1p4YIAD8o1Erffy8rQ90CHTcd197u9894aLrHibcHQrhgS6SPnpcAVCNy09tYLe5AqDJAuUWKDO5SJisYLGB1XHdrUVcQ0WtgEYFeg0YdOBrgEAvCDCAl9516bS4wra6morN1UapCfKvwcUiOFOocOqKYjuWp6745zXNibJK9REcjiww7QMqmjOADzAxwMCk30YofYdGwoN3C93bgX8NUXANVCsUV8Cpy3D6KlypgCKznhKLHqsSgMorFPRBGHz88fbxR2/wRqs3oNXqUWu0qNUaVCrX/CjixOl0YLfbcdisWKxmrOYqzFVGqozlOM3XcJqLUFlLCdSbCDGYaectdG0DvTpChyBQeXF9yrS5vOenAjh0XmFvDra/58ixkko+BNYCZe4M0Mag4f3fDyBmxqNwbzgoWlxTXJ2IZbLCp0dh30UvCpSutL3rPjrdHUGHO7tw15130bFjB4ICAzAY9Oh1WtRqFapWzjUCOByCzWbHbLFQYawiP/8KFy9d4ueL57h88SyXfjqO3niavmEljO8PHUK47ujVsQY7nPoFVvwdNnzD15VWxgN5DQ0w/Q8Ps+K9SdWk7dQfMQrYnTD7Uw3WiOmMf+JJ7usVib+ft1vlrVYrNpsNnU6HVqt1W6Y5OJ1OzGYzKpUKg8H9Hzoms5WLP+fxPzt3kfXJ66xJzKNdIPWnGQXXsNHCHzfD4kxeBv4M9RdCOUcuUHX0J7z7da5+0qD3jSa4YLmLv77xBgG+7hXKzMzk008/5fjx4xiNRkJCQujfvz/jxo2jb9++bus0xPnz59m8eTNZWVnk5+ej0+mIiIggLi6eMWOS0OuvvxvxMuiI7N6ZyNnPcuncSY7/nEG74Dp615BX4MeLcPAcNuDHptoeFeSlHJ/6EJI5CyldWv0iY71rT17yJjJ2+P1SbqyShiguLpYpU6aIWq2uGYn1Ln9/f0lPTxebzdaobl1s3rxZOnbs6FYGIMOGDZOzZ8+6rfvHtLmy42lE3q9+67QaKVuG7J2DTB+CtPHjNDC+uQ4IBJ7WalRf9Givvfrkg4rtL+MVOfQicnI+kjS0j5RV1DdAVVWVjB49ukml617z5s1rkvymTZtEr9c3K6NPnz6Sl5fXqH5a6mxZ/wRydB6SMUGRyYMUW88OmqsGvWYnqJ7E9c+3p3hYA52CIOQRMKT5emk2tPNTTkRGdLGVl1fUa3jZsmUekQdEr9fLV1991Uj5CxcuyB133OGxnClTpojD4agnIzk52emn57i/j3oD6FIhYAgEBMH8lm773UEB8A1rf0dmXeuXlZVJjx49PFYckMcee6yR8gsXLmyRDD8/Pzl16lRtfafTIUlJSdeA8JYscFtgGQEwGssrTpw9c7b27smTJzl37pznYoBDhw5x7dq12t92u539+/e3SEZFRQUHDx6s/W0ymfn5n5fPAcUt2Q+02DWqjFVn/5GdXfs7Pz8fm83WIhmlpaWUldWuRbBYLFy5cqWlqpCXl1f7/cKFC/x07twxXFsPj9GKsWE/cOjwIZOIy8p6vR5FadlKR6PRoNFcn4HVajU6ne4GNdyj7nSYlZVFaem1o7RwO9ia4JBz+PC3Ry9fvgxA9+7d8fX1bZGAO++8k5CQ6wFZr9cTERHRIhmKohAZGQm4Fkxf7t5didO+t0VCfgWmLVu2XEREbDabxMbGtiiAuZsKP/roI1EUxWMZXbt2laIi138CJ06ckNCwtp/cbJIamvaQ0Ki+/f55rbRURFz/Jvv6+nqkeEREhFy+fLmRAcxms0RHR3skQ1EUWbt2bW3dmTNn2miQ+3MzoAbcL/QBVKqXa7xARGTlypXi7e19Q8U7dOggWVlZjcjX4Pz589KvX79mDZCamip2uysDJjs7W8LC2mZyi1Jy9DQ9qfp27tL1H7m5ubUE/va3THnwwQdFo9HUU9hgMMioUaPk+PHjtWWzsrJkwoQJ8tRTT0nd/IS8vDx55plnJDAwsFGvR0ZGyvr168XpdIqIK8khacyYSuDB1hJsLnyr6ijhDo+MHDlq55YtHxpqdmsmk4nDhw+TnZ2N0WgkNDSU/v37ExUVVTtb5OTkMHjwYH755RcAOnfuzNdf76Njx061gnNzczl48CB5eXnodDoiIyMZNGgQQUFBtWXefnsps+fM/S/E8Wor+d8UzJo7d66jplc8wbp16xq59datWz2uLyKyY8cOCQ5ts4NmEh9vB5LbtQu3pqene6z8/v37RaPR1pL38fGRY8eOeVw/MzNTOnbs6AReuF0km5oNkkeOGmXJzT0jkydPluefny0mk6lZAk6nU9555x2JiIiQnj17yrp16zwm/8EHH8iwYcNk7549kjBylIl/Y+JWckJCgrVmLjaZTPLCCy/I+PHj5cyZMx6RMRqNUllZ6VHZiooKWbhwoSQmJta+DygsKJDomBg3SRq3gXx8QkKjhImioiKJ6NGjqnPnzqczMjKkoqLCHZcWweFwyJ49e+Shhx4qDQ8Pt1+8eLHe84LCAomOvr1GmBsfH293nzITZwWmAoGgvD9o0CBZvny5XLp0qcXEy8rK5JNPPpExY8aIl4/ffiAClWrqqFGjGhnelQwVYwVm3mryM9ylylQnTVmBaXXKrnr11Vdl0aJFEhMTI8nJybJ69WrZv3+/XL58uTYd32QySXl5uRQWFkp2drZ8/PHHkpaWJrGxsZKSkiJLly4Vg7fPYa7HoRvlBVm4hRmtM+Li4txkjBVKdEyMBXi6TlnfoKCAS7NmzRIRV5LyZ599Jj169JDx45+Q2NhYiY6OlqFDh8mIESMkLi5ORowYIUlJidKtWzdZv3695Ofni4jIihUrpE1YmAXoU0e+2yFYUFAgw4cPvyVGcJuBWZ2QZAdSGpS/Pyoqyvzmm2/KG2+8ITabTfbt2yepqanidDrFaDRKcXGxpKamyksvvSSFhYVSVlYmZrNZpk+fLj/88IOIiGzcuFHmzZsnjz/+uAC/b9BGcny8eyO0PpmzCfIJbqxdJxXN3biL8fPzd+Tm5srGjRslLS1NxowZI5s2baonY8mSJbJ8+Tv17q1Zs0YmT54s8+fPlyVLlkhxcbHce999Arhb7T3bjG6/2hOaTJSsTkVrqoFoX19fxwsvvCgiIidPnpRevXpJcnKyLFiwQNauXSuff/65TJkyRVJSUiQzM1M++OADSU9Pl6lTp0rPnj3l6NGjIiKyZcsW8ff3F+BPN9DRWlJS0pSOHs0OblNlm0qQbIY8wJjBg4dIUlKSfP7555KVlSUpKSlSWVkpOTk5kpmZKR999JEkJSXJ448/Lps3b5Zdu3bJ8ePHpaSkRCZOnCgnTpyQnJwcGTlypCQmJgrw8g3aazo4e5Aq2yBZerb4+vp+9yuTpSO7detWeOTIERk7dqwMHDhQtm3bJg2xePFiWb58eaP7GzZskMcee0xGjx4tu3fvlvj4eDMwoJk2ZyYkJLQ8WfpWpctrNJotu3btkry8PBk7dqxMnjxZDh06JBaLpUkDOBwOycnJkeeee04GDhwkR48elYsXL0pwcMgxbvRuoo4RWpwufwsPTIyKiYlxirjW/tu2bZPx48fL2LFjZcGCBbJx40YZN26cTJo0ST7++GN57bXXZMKECZKYmCirVq0So9EoIiJpaWnNuX9DuB0ODVF7YOIWHpnR63S6Lz/88MNaWXa7XU6ePCnvv/++pKenS1pamqSmpsrChQslIyNDvv3223qbqR9++EFCQkLOAY2PgDVvBM+OzNyCQ1N10adDhw4F33///Q17wx2uXLkiAwYMsOA64tZSeH5oiltzbK4uRnbv3r3066+/9ph8bm6uPPTQQw4gtZVten5srho1Byf3ZmZmNlJoy5Ytgmv6aC2GBgUFnX7llVduuDEqKSmRFStWSJcuXa4CU1rbmKIo6du3b28kf/v27aLRaPZS5+BkzZtUG7DT6XRqv/zyy981PD1a/bdVUWsVAnaXlpY+umjRohkbNmwY9+ijj3Z8oH9/2oeHo1KpKCoqIjs7m927dxedPn16J/AmN0hiaA4iUpifn9/ofmZmJna7fTGQ2VTd23F4ui2uxdYiRVHWKYqyAdfJ7glA55vURqsPT8P/s+Pz/wIVbfkW7E0G6AAAAABJRU5ErkJggg==" width="40" height="40" alt="Ícone One Pace"><div class="brand-copy"><strong>ONE PACE</strong><span>THE ADVENTURE</span></div></div><div class="nav-caption">NAVEGAÇÃO</div><nav>
<button data-p="home" class="on" onclick="go('home')"><svg viewBox="0 0 24 24"><path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V21h14V9.5"/><path d="M10 21v-6h4v6"/></svg>Início</button><button data-p="eps" onclick="go('eps')"><svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="2"/><path d="M7 3v18M17 3v18M3 8h4M3 12h4M3 16h4M17 8h4M17 12h4M17 16h4"/></svg>Episódios</button><button data-p="dl" onclick="go('dl')"><svg viewBox="0 0 24 24"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M4 21h16"/></svg>Baixar</button><button data-p="con" onclick="go('con')"><svg viewBox="0 0 24 24"><path d="m4 7 5 5-5 5"/><path d="M12 18h8"/></svg>Console</button></nav><div class="nav-divider"></div><div class="nav-caption">EXPLORE</div><a class="sidebar-link" href="https://onepaceptbr.github.io/" target="_blank" rel="noopener noreferrer"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M14 3h7v7m0-7L10 14M10 5H4v15h15v-6"/></svg>Baixar legendas</a><button class="sidebar-link" style="background:none;border:0;cursor:pointer;text-align:left" onclick="showInfo()"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 11v6m0-10v1"/></svg>Sobre o One Pace</button><div class="sidebar-bottom"><div class="local-info"><i></i><div><b id="local-label">Servidor local</b><small id="local-detail">Edge + PowerShell</small></div></div><div class="sidebar-version"><span>v1.2.0</span><span>PT-BR</span></div></div></aside>
<main><header class="topbar"><nav class="breadcrumb" aria-label="Caminho de navegação"><button onclick="go('home')">Sua aventura</button><span aria-hidden="true">/</span><b id="page-name">Início</b></nav><div class="top-actions"><span class="preview-pill" id="preview-label" hidden>PRÉVIA · DADOS ILUSTRATIVOS</span><button class="prog-pill" id="prog-pill" type="button" onclick="progOpen()" title="Marcar onde você parou"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 21s-7-6.2-7-11a7 7 0 0 1 14 0c0 4.8-7 11-7 11Z"/><circle cx="12" cy="10" r="2.5"/></svg><span id="prog-pill-text">Onde você parou?</span></button><form class="global-search" onsubmit="event.preventDefault();globalSearch()"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/></svg><input id="global-q" aria-label="Buscar saga ou episódio" placeholder="Buscar saga ou episódio..."><kbd>⌘ K</kbd></form></div></header><div class="offline" id="offline" role="alert" hidden><b>Sem conexão com o launcher</b><span id="offline-msg">Tentando reconectar...</span></div><div class="pages">
<div class="page on" id="home"><section class="hero"><img class="hero-art" src="https://images8.alphacoders.com/137/thumb-1920-1370478.jpeg" alt="Wallpaper de One Piece" width="1920" height="1080" fetchpriority="high"><div class="hero-content"><div class="eyebrow">O SEU PRÓXIMO DESTINO</div><div class="hero-wordmark">ONE <span>PACE</span></div><h1>Uma grande aventura.<br>Sem perder o rumo.</h1><p>O mundo de One Piece, no seu ritmo. Explore as sagas, baixe seus episódios e prepare as legendas em português.</p><div class="hero-meta"><span class="star">✦</span><span>Uma jornada. Infinitas histórias.</span><span style="opacity:.5">•</span><span class="meta-pill">PT-BR</span><span class="meta-pill">1080p</span></div><div class="hero-actions"><button class="b" onclick="go('dl')"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 21h16"/></svg>Baixar episódios</button><button class="b g" onclick="go('eps')"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path fill="currentColor" stroke="none" d="m8 4 13 8-13 8Z"/></svg>Meus episódios</button></div></div><div class="hero-corner"><span></span> GRAND LINE AWAITS</div></section><div class="home-content"><div class="section-head"><div><h2>Escolha sua próxima saga</h2><p>Do East Blue ao Novo Mundo. A jornada é sua.</p></div><div class="section-actions"><button class="text-button" onclick="go('dl')">Ver todas &nbsp; ↗</button><button class="arrow-button" aria-label="Sagas anteriores" onclick="shelfMove(-1)">‹</button><button class="arrow-button" aria-label="Próximas sagas" onclick="shelfMove(1)">›</button></div></div><div class="saga-shelf" id="home-sagas"></div><div class="section-head"><div><h2>Seus episódios, a bordo</h2><p>Cada episódio pronto é um passo mais perto do One Piece.</p></div><button class="text-button" onclick="go('eps')">Ver meus episódios &nbsp; ↗</button></div>
<div class="stats"><div class="stat"><small>EPISÓDIOS</small><b id="s1">–</b></div><div class="stat"><small>COM PT-BR</small><b id="s2">–</b></div><div class="stat"><small>FALTA JUNTAR</small><b id="s3">–</b></div><div class="stat"><small>FONTES</small><b id="s4">–</b></div></div>
<div class="section-head"><div><h2>Tudo pronto para zarpar</h2><p>As ferramentas que trabalham nos bastidores da sua aventura.</p></div><button class="text-button act" onclick="run('req')">Verificar requisitos &nbsp; ↗</button></div><div class="plugins"><div class="plugin"><div class="plugin-icon">ƒ</div><div class="plugin-copy"><b>FFmpeg</b><p>Processamento de vídeo</p></div><span class="plugin-state" id="plugin-ffmpeg"><i></i>Verificando</span></div><div class="plugin"><div class="plugin-icon">↓</div><div class="plugin-copy"><b>Aria2c</b><p>Download de episódios</p></div><span class="plugin-state" id="plugin-aria"><i></i>Verificando</span></div><div class="plugin"><div class="plugin-icon">M</div><div class="plugin-copy"><b>MKVToolNix</b><p>Legendas e fontes</p></div><span class="plugin-state" id="plugin-mkv"><i></i>Verificando</span></div></div><div class="reqbox" id="reqbox" style="display:none"><div><b>Antes de começar: instale os requisitos</b><p id="reqtxt">FFmpeg, MKVToolNix e aria2 são necessários para o launcher funcionar.</p></div><button class="b act" onclick="run('req')">Instalar requisitos</button></div>
<div class="reqok" id="reqok" style="display:none">✓ Requisitos instalados</div>
<div class="note"><span><b>As legendas não são automáticas.</b> Baixe os .ass (ou o .zip) no site e coloque na pasta <b>Legendas</b>, ao lado do programa.</span><a class="gb" href="https://onepaceptbr.github.io/" target="_blank">Site das legendas</a><button class="gb act" onclick="impLeg()">Importar legendas</button></div>
<details class="ferr"><summary>Ferramentas</summary>
<div class="row"><div>Episódios novos<p>Atualiza as fontes e junta as legendas de todos os episódios.</p></div><button class="b act" onclick="run('tudo')">Executar</button></div>
<div class="row"><div>Juntar legendas<p>Refaz todos os episódios que têm .ass.</p></div><button class="b act" onclick="run('juntar')">Juntar</button></div>
<div class="row"><div>Escolher episódios<p>Abre a janela do Windows para escolher os arquivos.</p></div><button class="b act" onclick="abrir()">Escolher...</button></div>
<div class="row"><div>Atualizar fontes<p>Copia para a pasta Fontes as fontes dos vídeos novos.</p></div><button class="b act" onclick="run('fontes')">Atualizar</button></div></details><div class="footer-note"><span>Feito para quem carrega o espírito de um Chapéu de Palha.</span><span>ONE PACE · LEGENDAS PT-BR</span></div></div></div>
<div class="page" id="eps"><div class="head"><div><div class="page-title"><button class="title-back" aria-label="Voltar em Episódios" onclick="launcherBack('eps')" hidden><svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="m15 18-6-6 6-6"/></svg></button><h1>Episódios</h1></div><div class="sub">Seus episódios por saga e arco, com o status da legenda.</div></div><div class="hbtn"><button class="gb" type="button" id="eps-saga-btn" hidden onclick="eSagaTodos()" title="Ver todos os episódios desta saga">Saga inteira</button><button class="gb" type="button" onclick="progOpen()" title="Marcar onde você parou">Alterar progresso</button><button class="gb danger act" type="button" data-del-seen onclick="delSeen()" title="Mover para a Lixeira os episódios que você já assistiu" disabled>Excluir assistidos</button></div></div>
<div id="ecards"><div class="cards" id="ecgrid"><span class="dim">Carregando seus episódios...</span></div></div>
<div id="esaga" style="display:none"><div class="atool"><button class="b g" onclick="eView('sagas')">← Sagas</button><h2 id="estit"></h2></div><div class="cards" id="eagrid"></div></div>
<div id="earc" style="display:none"><div class="atool"><button class="b g" onclick="eVoltar()">← Voltar</button><h2 id="eatit"></h2></div><div class="filt"><div class="chips" id="fchips"></div><input id="eq" type="hidden"></div><div id="list"></div></div></div>
<div class="page" id="dl"><div class="head"><div><div class="page-title"><button class="title-back" aria-label="Voltar em Baixar" onclick="launcherBack('dl')" hidden><svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="m15 18-6-6 6-6"/></svg></button><h1>Baixar</h1></div><div class="sub">Busca os episódios no Nyaa e baixa direto para a pasta dos vídeos.</div></div><div class="hbtn"><button class="gb" type="button" id="dl-saga-btn" hidden onclick="sagaTodas()" title="Buscar todos os arcos desta saga de uma vez">Saga inteira</button><button class="gb act" onclick="impLeg()" title="Importar legendas (.zip ou .ass)"><svg viewBox="0 0 24 24"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M12 12v6M9 15h6"/></svg>Importar legendas</button></div></div>
<div id="dcards"><input id="bq" type="hidden"><div class="cards" id="cgrid"></div></div>
<div id="dsaga" style="display:none"><div class="atool"><button class="b g" onclick="viewSet('sagas')">← Sagas</button><h2 id="stit"></h2></div><div class="cards" id="agrid"></div></div>
<div id="darc" style="display:none"><div class="arc-heading"><button class="b g" onclick="voltar()">← Voltar</button><h2 id="atit"></h2></div><div class="download-controls"><span class="dim" id="bsel"></span><label class="chkl"><input type="checkbox" id="bext" checked onchange="filtra();bmarcar()"><span>Versões Extended<small>Incluir episódios estendidos</small></span></label><label class="chkl"><input type="checkbox" data-hide-seen onchange="progHide(this.checked)" disabled><span>Ocultar já assistidos<small data-hide-count>Defina onde você parou primeiro</small></span></label><label class="quality-control"><span>QUALIDADE DO VÍDEO</span><select aria-label="Qualidade do vídeo" id="bqual" onchange="filtra();bmarcar()" title="Qualidade do vídeo"><option value="best">Melhor qualidade</option><option value="1080">1080p</option><option value="720">720p</option><option value="480">480p</option><option value="all">Todas</option></select></label><button class="gb" id="bpk" style="display:none" onclick="packsTodos()" title="Recolher ou expandir a lista de episódios de todos os packs">Recolher packs</button><div class="selection-controls"><span>SELECIONAR EPISÓDIOS</span><div class="seg" title="Shift+clique marca um intervalo"><button onclick="marcar('novo')">Novos</button><button onclick="marcar('all')">Todos</button><button onclick="marcar('none')">Limpar</button></div></div></div><div class="list-caption"><span>EPISÓDIOS DISPONÍVEIS</span><span>Selecione para baixar · Shift + clique para um intervalo</span></div><div id="bres"></div></div>
</div>
<div class="page" id="con"><h1>Console</h1><div class="sub">Acompanhe cada etapa da sua aventura. Sem nada escondido.</div><div class="console-header"><div class="console-heading"><i></i>PowerShell · Servidor local &nbsp; / &nbsp; FFmpeg · Aria2c · MKVToolNix</div><button class="gb" onclick="clearConsole()">Limpar console</button></div><pre id="log"></pre></div></div></main></div>
<div class="bar"><span class="bar-brand">ONE PACE &nbsp; /</span><span class="dot" id="dot"></span><span id="st">Pronto</span><span class="dim" id="st2"></span><span id="er" style="color:#f87171;font-size:12px"></span><div class="prog"><i id="pg"></i></div><button class="b g" id="stop" style="display:none" onclick="api('/api/stop')">Parar</button><button class="play" id="play">▶ ASSISTIR</button></div>
<script>
const $=s=>document.querySelector(s);
let from=0,busy=false,EPS=[],info='',det='',BR=[],ALL=[],SEL=new Set(),PK={},LAST=-1,BT=0,CUR=-1,CAPAS={},capasOk=false,loading=false,PKC=new Set();
const asArr=v=>Array.isArray(v)?v:(v?[v]:[]);
const esc=s=>String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/"/g,'&quot;');
const A=(k,n,q,img,im)=>({k,n,q:q||n,img,im});
const SAGAS=[
{s:'eastblue',n:'Saga 1 - East Blue',a:[A('1','Romance Dawn'),A('2','Orange Town'),A('3','Syrup Village'),A('4','Gaimon'),A('5','Baratie'),A('6','Arlong Park'),A('6.5',"Buggy's Crew",'Buggy',"The Adventures of Buggy's Crew"),A('7','Loguetown')]},
{s:'arabasta',n:'Saga 2 - Alabasta',a:[A('8','Reverse Mountain'),A('9','Whisky Peak','Whisky Peak|Whiskey Peak'),A('9.5','Koby-Meppo','Koby-Meppo|Koby Meppo','The Trials of Koby-Meppo'),A('10','Little Garden'),A('11','Drum Island'),A('12','Alabasta','Arabasta|Alabasta','Alabasta')]},
{s:'skypiea',n:'Saga 3 - Skypiea',a:[A('13','Jaya'),A('14','Skypiea')]},
{s:'waterseven',n:'Saga 4 - Water Seven',a:[A('15','Long Ring Long Land'),A('16','Water Seven','Water Seven|Water 7','Water Seven'),A('17','Enies Lobby'),A('18','Post-Enies Lobby')]},
{s:'thrillerbark',n:'Saga 5 - Thriller Bark',a:[A('19','Thriller Bark')]},
{s:'marineford',n:'Saga 6 - Marineford',a:[A('20','Sabaody Archipelago'),A('21','Amazon Lily'),A('22','Impel Down'),A('22.5','Straw Hats','Straw Hats','The Adventures of the Straw Hats'),A('23','Marineford'),A('24','Post-War')]},
{s:'fishmanisland',n:'Saga 7 - Fishman Island',a:[A('25','Return to Sabaody'),A('26','Fish-Man Island','Fish-Man|Fishman','Fishman Island')]},
{s:'dressrosa',n:'Saga 8 - Dressrosa',a:[A('27','Punk Hazard'),A('28','Dressrosa')]},
{s:'wholecake',n:'Saga 9 - Whole Cake Island',a:[A('29','Zou'),A('30','Whole Cake Island'),A('30.5',"Wapol's Hurrah",'Wapol','Wapol\'s Omnivorous Hurrah'),A('31','Reverie','Levely|Reverie')]},
{s:'wano',n:'Saga 10 - Wano',a:[A('32','Wano'),A('32b','Onigashima',null,null,['onigashima2.png','32 - Wano.png'])]},
{s:'final',n:'Saga 11 - Final',a:[A('33','Egghead'),A('34','Elbaph')]}];
const IMG='https://onepaceptbr.github.io/Imagens/';
const imgs=x=>(x.im||[x.k.replace(/b$/,'')+' - '+(x.img||x.n)+'.png']).map(f=>IMG+encodeURIComponent(f));
const lab=x=>'Arco '+x.k.replace(/b$/,'')+' - '+x.n;
const ICO_DL='<svg viewBox="0 0 24 24"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M4 21h16"/></svg>';
const ICO_PK='<svg viewBox="0 0 24 24"><path d="M21 8 12 3 3 8v8l9 5 9-5z"/><path d="m3 8 9 5 9-5"/><path d="M12 13v8"/></svg>';
const T={ok:'PT-BR embutida',pend:'Falta juntar',nosub:'Sem .ass',chk:'Verificando...'};
const C={Red:'#f87171',Green:'#4ade80',Yellow:'#facc15',DarkYellow:'#fbbf24',Cyan:'#22d3ee',DarkGray:'#888'};
const csrc=v=>/^https?:/i.test(v)?v:'/capa?f='+encodeURIComponent(v);

/* ---------- capas e cards ---------- */
function arcCount(q){const re=new RegExp('\\] ('+q.split('|').map(a=>a.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')).join('|')+')[^\\[]*(?:\\[|\\.mkv|$)');return EPS.filter(x=>re.test(x.n)).length}
function cover(srcs,n){if(!srcs.length)return `<span class="cv ph" data-n="${n}"></span>`;return `<span class="cv" data-n="${n}"><img src="${srcs[0]}" data-c="${srcs.slice(1).join('|')}" alt="" referrerpolicy="no-referrer" onerror="semCapa(this)"></span>`}
function semCapa(i){const n=(i.dataset.c||'').split('|').filter(Boolean);if(n.length){i.dataset.c=n.slice(1).join('|');i.src=n[0];return}i.parentNode.classList.add('ph');i.remove()}
function card(click,cv,titulo,c){return `<button class="card" onclick="${click}">${cv}<span class="ct">${titulo}</span><span class="cc${c?' has':''}">${c?c+' no PC':'Nenhum'}</span></button>`}
function cards(){$('#cgrid').innerHTML=SAGAS.map((g,i)=>card('abrirSaga('+i+')',cover(CAPAS[g.s]?[csrc(CAPAS[g.s])]:[],i+1),g.n,g.a.reduce((t,x)=>t+arcCount(x.q),0))).join('')}
function arcCards(){const g=SAGAS[CUR];$('#agrid').innerHTML=g.a.map((x,j)=>card('abrirArco('+j+')',cover(imgs(x),x.k.replace(/b$/,'')),lab(x),arcCount(x.q))).join('')}
async function capas(){if(capasOk)return;capasOk=true;try{const r=await api('/api/capas');CAPAS=r.m||{};cards();eRefresh()}catch(e){capasOk=false}}

/* ---------- navegacao da aba Baixar ---------- */
function viewSet(v){$('#dcards').style.display=v=='sagas'?'':'none';$('#dsaga').style.display=v=='arcs'?'':'none';$('#darc').style.display=v=='eps'?'':'none';upPlay()}
function abrirSaga(i){CUR=i;const g=SAGAS[i];if(g.a.length==1){abrirArco(0);return}$('#stit').textContent=g.n;arcCards();viewSet('arcs')}
function abrirArco(j){ARCJ=j;const g=SAGAS[CUR],x=g.a[j];$('#atit').textContent=g.a.length==1?g.n:lab(x);iniBusca(x.q)}
function sagaTodas(){ARCJ=-1;const g=SAGAS[CUR];$('#atit').textContent=g.n+' (inteira)';iniBusca(g.a.map(x=>x.q))}
function iniBusca(q){ALL=[];BR=[];SEL=new Set();PK={};BT++;viewSet('eps');bcont();buscar(q)}
const ehLink=v=>/^magnet:\?xt=/i.test(v)||/nyaa\.si\/(view|download)\/\d+/i.test(v);
function buscarTxt(){const q=$('#bq').value.trim();if(!q)return;CUR=-1;ARCJ=-1;if(ehLink(q)){abrirLink(q);return}$('#atit').textContent=q;iniBusca(q)}
function voltar(){viewSet(CUR>=0&&SAGAS[CUR].a.length>1?'arcs':'sagas')}
function abrirLink(v){v=(v||'').trim();let u='',t='';
if(/^magnet:\?xt=/i.test(v)){u=v;const m=v.match(/[?&]dn=([^&]+)/);try{t=m?decodeURIComponent(m[1].replace(/\+/g,' ')):'Magnet'}catch(e){t='Magnet'}}
else{const m=v.match(/nyaa\.si\/(?:view|download)\/(\d+)/i);if(m){u='https://nyaa.si/download/'+m[1]+'.torrent';t='Nyaa #'+m[1]}}
if(!u){alert('Cole um link do Nyaa (nyaa.si/view/...) ou um magnet.');return}
$('#atit').textContent=t;ALL=[{t,u,pack:true,sz:'',se:'',st:'novo',k:t}];SEL=new Set();PK={};BT++;viewSet('eps');filtra();autoPacks()}

/* ---------- barra de baixo ---------- */
function nSel(){let n=0;for(const x of BR){if(x.pack){const p=PK[x.t];if(p&&p.sel)n+=p.sel.size}else if(SEL.has(x.t))n++}return n}
function upPlay(){const b=$('#play');if(!b)return;if($('#dl').classList.contains('on')&&$('#darc').style.display!='none'){const n=nSel();b.innerHTML=ICO_DL+'BAIXAR'+(n?' ('+n+')':'');b.disabled=!n||busy;b.onclick=baixar}else{b.innerHTML='▶ ASSISTIR';b.disabled=false;b.onclick=assistir}}
function go(p){document.querySelectorAll('.page').forEach(e=>e.classList.toggle('on',e.id==p));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('on',e.dataset.p==p));if(p=='eps'){load();capas()}if(p=='dl'){cards();capas()}upPlay()}
async function api(u){return (await fetch(u)).json()}
async function assistir(){const r=await api('/api/vlc');if(!r.ok)alert('VLC não encontrado.')}
async function run(a,ep=''){const r=await api('/api/run?a='+a+'&ep='+encodeURIComponent(ep));if(!r.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}
async function abrir(){const r=await api('/api/pick');if(!r.names||!r.names.length)return;
const x=await (await fetch('/api/run?a=sel',{method:'POST',body:JSON.stringify({names:r.names.map(p=>p.split('\\').pop())})})).json();if(!x.ok){alert('Já tem uma tarefa rodando.');return}$('#log').textContent='';from=0;go('con')}

/* ---------- aba Episodios ---------- */
async function load(){if(loading)return;loading=true;req();try{let d;do{d=await api('/api/episodes');draw(d)}while(d.resto>0)}catch(e){}loading=false}
function draw(d){const e=asArr(d.eps);EPS=e;$('#s1').textContent=e.length;$('#s2').textContent=e.filter(x=>x.s=='ok').length;$('#s3').textContent=e.filter(x=>x.s=='pend').length;$('#s4').textContent=d.fontes;EMAP={};EPS.forEach(x=>{EMAP[x.n]=epArc(x.n)});cards();eRefresh()}
let FILT='all',EMAP={},ES={v:'sagas',i:-1,j:-1,o:false},ARX=null;const FL=[['all','Todos'],['ok','Com PT-BR'],['pend','Falta juntar'],['nosub','Sem .ass']];
function setF(f){FILT=f;drawList()}
function arcOf(n){const m=n.match(/^\[[^\]]*\]\[[^\]]*\]\s*(.+?)\s+\d+(?:\s+Extended)?\s*\[/);return m?m[1]:'Outros'}
function chOf(n){const m=n.match(/^\s*\[(?:One Pace\]\[)?(\d+)/);return m?+m[1]:1e9}
function arcRx(){if(ARX)return ARX;ARX=[];SAGAS.forEach((g,i)=>g.a.forEach((x,j)=>x.q.split('|').forEach(a=>ARX.push({i,j,l:a.length,re:new RegExp('\\] '+a.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'[^\\[]*(?:\\[|\\.mkv|$)')}))));return ARX}
function epArc(n){let b=null,bl=-1;for(const r of arcRx())if(r.l>bl&&r.re.test(n)){b=r;bl=r.l}return b?[b.i,b.j]:null}
function eIn(x,i,j){const m=EMAP[x.n];return !!m&&m[0]==i&&(j<0||m[1]==j)}
function eArcsCom(i){return SAGAS[i].a.map((x,j)=>({x,j,c:EPS.filter(e=>eIn(e,i,j)).length})).filter(o=>o.c)}
function eCards(){const cs=[];SAGAS.forEach((g,i)=>{const c=EPS.filter(e=>eIn(e,i,-1)).length;if(c)cs.push(card('eSaga('+i+')',cover(CAPAS[g.s]?[csrc(CAPAS[g.s])]:[],i+1),g.n,c))});
const o=EPS.filter(e=>!EMAP[e.n]).length;if(o)cs.push(card('eOutros()',cover([],'?'),'Outros',o));
$('#ecgrid').innerHTML=cs.join('')||'<span class="dim">Nenhum episódio encontrado. Coloque os .mkv na pasta do programa (ou numa subpasta, como Episódios) ou baixe pela aba Baixar.</span>'}
function eArcCards(){$('#eagrid').innerHTML=eArcsCom(ES.i).map(o=>card('eArco('+o.j+')',cover(imgs(o.x),o.x.k.replace(/b$/,'')),lab(o.x),o.c)).join('')}
function eView(v){ES.v=v;$('#ecards').style.display=v=='sagas'?'':'none';$('#esaga').style.display=v=='arcs'?'':'none';$('#earc').style.display=v=='eps'?'':'none';eRefresh()}
function eRefresh(){if(ES.v=='sagas')eCards();else if(ES.v=='arcs')eArcCards();else drawList()}
function eSaga(i){ES.i=i;ES.o=false;const a=eArcsCom(i);if(a.length==1){eArco(a[0].j);return}ES.j=-1;$('#estit').textContent=SAGAS[i].n;eView('arcs')}
function eArco(j){ES.j=j;ES.o=false;$('#eatit').textContent=lab(SAGAS[ES.i].a[j]);$('#eq').value='';eView('eps')}
function eSagaTodos(){ES.j=-1;ES.o=false;$('#eatit').textContent=SAGAS[ES.i].n+' (inteira)';$('#eq').value='';eView('eps')}
function eOutros(){ES.i=-1;ES.j=-1;ES.o=true;$('#eatit').textContent='Outros';$('#eq').value='';eView('eps')}
function eVoltar(){eView(!ES.o&&ES.i>=0&&eArcsCom(ES.i).length>1?'arcs':'sagas')}
function drawList(){const q=($('#eq').value||'').toLowerCase(),sc=EPS.filter(x=>ES.o?!EMAP[x.n]:eIn(x,ES.i,ES.j)),cnt=k=>k=='all'?sc.length:sc.filter(x=>x.s==k).length;
$('#fchips').innerHTML=FL.map(f=>`<button class="chip2${FILT==f[0]?' on':''}" onclick="setF('${f[0]}')">${f[1]}<b>${cnt(f[0])}</b></button>`).join('');
const l=sc.filter(x=>(FILT=='all'||x.s==FILT)&&x.n.toLowerCase().includes(q));
l.sort((p,r)=>{const a=parseEp(p.n),b=parseEp(r.n);return (a.num||9999)-(b.num||9999)||(a.ext>b.ext?1:a.ext<b.ext?-1:0)||chOf(p.n)-chOf(r.n)||p.n.localeCompare(r.n)});
$('#list').innerHTML=l.map(x=>`<div class="ep"><span>${esc(x.n)}</span><span class="chip ${x.s}">${T[x.s]}</span></div>`).join('')||'<span class="dim">Nenhum episódio nesse filtro.</span>'}
async function req(){try{const r=await api('/api/req'),ok=r.ffmpeg&&r.mkv&&r.aria;$('#reqbox').style.display=ok?'none':'';$('#reqok').style.display=ok?'':'none';if(!ok)$('#reqtxt').textContent='Faltam: '+[!r.ffmpeg&&'FFmpeg',!r.mkv&&'MKVToolNix',!r.aria&&'aria2'].filter(Boolean).join(', ')+'. O launcher precisa deles para baixar episódios e juntar legendas.'}catch(e){}}

/* ---------- resultados da busca (episodios e packs) ---------- */
const VAZIO='<div class="dim" style="white-space:normal;margin-bottom:10px">Nada encontrado no Nyaa. Se for um pack, cole aqui o link do Nyaa ou o magnet:</div><div class="tools2"><input id="lnk" style="flex:1;width:auto" placeholder="https://nyaa.si/view/... ou magnet:?xt=..." onkeydown="if(event.key==\'Enter\')abrirLink(document.getElementById(\'lnk\').value)"><button class="b" onclick="abrirLink(document.getElementById(\'lnk\').value)">Abrir link</button></div>';
let DBG=[],LQ='';
function dbgTxt(){return '<div class="dim" style="white-space:normal;margin-top:10px;font-size:12px">'+DBG.map(esc).join('<br>')+'</div><div style="margin-top:8px"><button class="gb" onclick="window.open(\'https://nyaa.si/?f=0&c=0_0&q=\'+encodeURIComponent(\'one pace \'+LQ.split(\'|\')[0]))">Ver essa busca no Nyaa</button></div>'}
/* ordem crescente: pelos arcos da saga (como no site), depois numero do episodio; sem saga, pelo capitulo */
const nz=t=>t.toLowerCase().replace(/[^a-z0-9]/g,'');
let ARCJ=-1;
/* arco do item = o de nome mais especifico que aparece no titulo (ex.: "Post-Enies Lobby" ganha de "Enies Lobby") */
function arcIdx(x){if(CUR<0)return 0;const t=nz(x.t),a=SAGAS[CUR].a;let b=999,bl=0;for(let i=0;i<a.length;i++)for(const z of a[i].q.split('|')){const w=nz(z);if(t.includes(w)&&w.length>bl){bl=w.length;b=i}}return b}
/* um episodio = arco + numero (+ Extended/Alternate). O numero do episodio tem 2 digitos (01, 63); "Water 7" tem 1 digito e e parte do nome do arco */
const nomeArco=s=>s.toLowerCase().replace(/arabasta/g,'alabasta').replace(/whiskey/g,'whisky').replace(/[^a-z0-9]/g,'').replace(/^water7/,'waterseven');
function parseEp(t){const b=t.replace(/\[[^\]]*\]/g,' ').replace(/\.mkv/ig,' ').replace(/\(\d+\)/g,' ').replace(/\s+/g,' ').trim(),re=/(?<![\w.])(\d{1,3})(?![\w.])/g;let m,u=null,d=null;while((m=re.exec(b))){u=m;if(m[1].length>1)d=m}
const k=d||u;if(!k)return{arc:nomeArco(b),num:0,ext:''};const resto=b.slice(k.index+k[0].length);return{arc:nomeArco(b.slice(0,k.index)),num:+k[1],ext:/extended/i.test(resto)?'e':/alternate/i.test(resto)?'a':''}}
function epNum(x){return x.pack?0:(parseEp(x.t).num||9999)}
function ordena(l){if(CUR>=0&&ARCJ>=0)l=l.filter(x=>{const a=arcIdx(x);return a==ARCJ||a==999});return l.map(x=>({x,a:arcIdx(x),n:epNum(x),e:/Extended|Alternate/i.test(x.t)?1:0,c:chOf(x.t)})).sort((p,r)=>p.a-r.a||(CUR<0?p.c-r.c||p.n-r.n:p.n-r.n)||p.e-r.e||p.c-r.c||p.x.t.localeCompare(r.x.t)).map(o=>o.x)}
async function buscar(q){const terms=[].concat(q).join('|').split('|').map(x=>x.trim()).filter(Boolean);LQ=terms.join('|');DBG=[];const my=++BT;
ALL=[];BR=[];SEL=new Set();PK={};bcont();const packs=terms.length<=3,M=new Map();let erro='',n=0;
/* cada termo e buscado sozinho (igual ao card do arco); a saga inteira e a uniao de todos */
for(const t of terms){$('#bres').textContent='Buscando'+(terms.length>1?' ('+(++n)+'/'+terms.length+')':'')+'...';
for(const pk of(packs?[0,1]:[0])){let r;try{r=await api('/api/buscar?pk='+pk+'&q='+encodeURIComponent(t))}catch(e){erro=e.message;continue}
if(my!=BT)return;if(r.erro)erro=r.erro;DBG=DBG.concat(asArr(r.dbg));for(const x of asArr(r.items))if(!M.has(x.t))M.set(x.t,x)}}
if(my!=BT)return;if(!M.size&&erro){$('#bres').textContent='Erro: '+erro;return}
ALL=ordena([...M.values()]);filtra();bmarcar();autoPacks()}
const resOf=t=>+((t.match(/\[(\d{3,4})p\]/)||[0,0])[1]);
const keyOf=t=>{const p=parseEp(t);return p.arc+' '+p.num+p.ext};
const idOf=x=>+((x.u||'').match(/download\/(\d+)/)||[0,0])[1];
const melhor=(a,b)=>resOf(a.t)!=resOf(b.t)?resOf(a.t)>resOf(b.t):idOf(a)>idOf(b);
function filtra(){LAST=-1;const q=$('#bqual').value,ext=$('#bext').checked;
let l=ALL.filter(x=>x.pack||ext||!/Extended/i.test(x.t));
if(q!='all'&&q!='best')l=l.filter(x=>x.pack||resOf(x.t)==+q);
if(q!='all'){/* um item por episodio: maior resolução; empate = o mais novo no Nyaa (Arabasta e Alabasta contam como o mesmo) */
const m=new Map();for(const x of l){if(x.pack)continue;const k=keyOf(x.t),b=m.get(k);if(!b||melhor(x,b))m.set(k,x)}l=l.filter(x=>x.pack||m.get(keyOf(x.t))===x)}
if(q!='all'){/* packs: mesma regra de qualidade (nao remove pack por causa de episodio solto do arco) */
const an=x=>x.pack?nomeArco(x.t.replace(/\[[^\]]*\]/g,' ').replace(/\.mkv/ig,' ').replace(/\(defunct\)/ig,' ')):parseEp(x.t).arc;
if(q=='best'){const m=new Map();for(const x of l){if(!x.pack)continue;const k=an(x),b=m.get(k);if(!b||resOf(x.t)>resOf(b.t))m.set(k,x)}l=l.filter(x=>!x.pack||m.get(an(x))===x)}
else l=l.filter(x=>!x.pack||!resOf(x.t)||resOf(x.t)==+q);}
BR=l;const ok=new Set(BR.map(x=>x.t));SEL=new Set([...SEL].filter(t=>ok.has(t)));render()}
function render(){const ST={ok:['ok','Já tem'],pend:['pend','Versão diferente'],novo:['nw','Novo']};
$('#bres').innerHTML=BR.map((x,i)=>x.pack?renderPack(x,i):`<label class="ep"><span><input type="checkbox" ${SEL.has(x.t)?'checked':''} onclick="tog(event,${i})">${esc(x.t)}</span><span><small>${x.sz} · ${x.se} seeds</small> <span class="chip ${ST[x.st][0]}">${ST[x.st][1]}</span></span></label>`).join('')||(VAZIO+dbgTxt());document.querySelectorAll('input[data-ind]').forEach(e=>{e.indeterminate=true});pkBtn();bcont()}
function renderPack(x,i){const p=PK[x.t],cl=PKC.has(x.t),ok=!!(p&&p.files&&p.files.length),n=ok?p.sel.size:0,tot=ok?p.files.length:0;
const cb=ok?`<input type="checkbox" ${(n&&n==tot)?'checked':''} ${(n&&n<tot)?'data-ind="1"':''} onclick="pall(event,${i})" title="Marcar ou desmarcar todos os episódios deste pack">`:'';
let h=`<div class="ep pkh" onclick="pcol(${i})" title="Clique para recolher ou expandir"><span>${cb}<i class="chev">${cl?'▸':'▾'}</i>${ICO_PK}${esc(x.t)}</span><span><small>${ok?n+'/'+tot+' ep. · ':''}${x.sz}${x.se?' · '+x.se+' seeds':''}</small></span></div>`;
if(!p||p.loading)return h+'<div class="pkm">Lendo a lista de episódios do pack...</div>';
if(p.erro)return h+`<div class="pkm" style="color:#f87171">Erro: ${esc(p.erro)} <button class="gb" onclick="listarPack(BR[${i}].t)">Tentar de novo</button></div>`;
if(!p.files.length)return h+'<div class="pkm">Esse pack não tem arquivos de vídeo.</div>';
if(cl)return h;
return h+(p.oculto?`<div class="pkm">${p.oculto} episódio(s) anterior(es) ao Onigashima ${ONI_EP} já estão no arco Wano e foram ocultados.</div>`:'')+p.files.map((f,j)=>`<label class="ep in"><span><input type="checkbox" ${p.sel.has(f.i)?'checked':''} onclick="ptog(event,${i},${j})">${esc(f.n)}</span><span><small>${f.sz}</small> <span class="chip ${f.st=='ok'?'ok':'nw'}">${f.st=='ok'?'Já tem':'Novo'}</span></span></label>`).join('')}
function pcol(i){const t=BR[i].t;if(PKC.has(t))PKC.delete(t);else PKC.add(t);render()}
function pall(e,i){e.stopPropagation();const p=PK[BR[i].t];if(!p||!p.files)return;p.sel=e.target.checked?new Set(p.files.map(f=>f.i)):new Set();p.last=-1;render()}
function packsTodos(){const k=BR.filter(x=>x.pack),todos=k.length&&k.every(x=>PKC.has(x.t));k.forEach(x=>{if(todos)PKC.delete(x.t);else PKC.add(x.t)});render()}
function pkBtn(){const b=$('#bpk');if(!b)return;const k=BR.filter(x=>x.pack);b.style.display=k.length?'':'none';b.textContent=k.length&&k.every(x=>PKC.has(x.t))?'Expandir packs':'Recolher packs'}
function autoPacks(){BR.forEach(x=>{if(x.pack&&!PK[x.t])listarPack(x.t)})}
async function listarPack(t){const x=ALL.find(y=>y.t==t);if(!x)return;const my=BT;PK[t]={loading:true};render();let r;
try{r=await (await fetch('/api/pack',{method:'POST',body:JSON.stringify({u:x.u})})).json()}catch(e){r={erro:e.message}}
if(my!=BT)return;if(r.erro){PK[t]={erro:r.erro};render();return}
let files=asArr(r.files),oculto=0;
/* Onigashima: o pack repete episodios que ja estao no arco Wano (ate o Wano 63 = capitulos 1014-1015); mostra so do capitulo 1016 em diante */
if(/onigashima/i.test(t)){const n0=files.length;files=files.filter(f=>oniOk(f.n));oculto=n0-files.length}files=ordPack(files);
PK[t]={tf:r.tf,root:r.root,files,oculto,sel:new Set(files.filter(f=>f.st=='novo').map(f=>f.i)),last:-1};render()}
const ONI_EP=20,ONI_CAP=1000;
/* mostra "Onigashima 30" em diante; sem esse numero no nome, usa o capitulo do comeco do nome (1015 em diante) */
function oniOk(n){const m=n.match(/onigashima\s+0*(\d{1,3})\b/i);if(m)return +m[1]>=ONI_EP;const c=n.match(/^\s*\[(?:One Pace\]\[)?(\d{3,4})/i);return !c||+c[1]>=ONI_CAP}
/* ordem crescente: capitulo do comeco do nome; sem ele, Onigashima antes de End of Wano, depois o numero */
function ordPack(f){const cap=n=>{const m=n.match(/^\s*\[(?:One Pace\]\[)?(\d{3,4})/i);return m?+m[1]:1e9};return f.map(x=>({x,c:cap(x.n),g:/onigashima/i.test(x.n)?0:1,p:(parseEp(x.n).num||9999)})).sort((a,b)=>a.c-b.c||a.g-b.g||a.p-b.p||a.x.n.localeCompare(b.x.n)).map(o=>o.x)}
function tog(e,i){const c=e.target.checked;if(e.shiftKey&&LAST>=0){const a=Math.min(LAST,i),z=Math.max(LAST,i);for(let k=a;k<=z;k++){if(BR[k].pack)continue;if(c)SEL.add(BR[k].t);else SEL.delete(BR[k].t)}LAST=i;render();return}
if(c)SEL.add(BR[i].t);else SEL.delete(BR[i].t);LAST=i;bcont()}
function ptog(e,i,j){const p=PK[BR[i].t],c=e.target.checked;if(e.shiftKey&&p.last>=0){const a=Math.min(p.last,j),z=Math.max(p.last,j);for(let k=a;k<=z;k++){if(c)p.sel.add(p.files[k].i);else p.sel.delete(p.files[k].i)}p.last=j;render();return}
if(c)p.sel.add(p.files[j].i);else p.sel.delete(p.files[j].i);p.last=j;bcont()}
function bcont(){const n=nSel();$('#bsel').textContent=n?n+' selecionado(s)':'';upPlay()}
function marcar(m){SEL=new Set(BR.filter(x=>!x.pack&&(m=='all'||(m=='novo'&&x.st=='novo'))).map(x=>x.t));
BR.forEach(x=>{const p=PK[x.t];if(x.pack&&p&&p.files)p.sel=new Set(p.files.filter(f=>m=='all'||(m=='novo'&&f.st=='novo')).map(f=>f.i))});render()}
function bmarcar(){marcar('novo')}
async function baixar(){const it=[];
BR.forEach(x=>{if(x.pack){const p=PK[x.t];if(p&&p.files&&p.sel.size)it.push({t:x.t,u:x.u,tf:p.tf,root:p.root,sel:[...p.sel].sort((a,b)=>a-b).join(',')})}else if(SEL.has(x.t))it.push({t:x.t,u:x.u,defunct:x.defunct})});
if(!it.length)return;const r=await (await fetch('/api/baixar',{method:'POST',body:JSON.stringify({items:it})})).json();
if(!r.ok){alert('Já tem uma tarefa rodando, ou a seleção não é válida.');return}$('#log').textContent='';from=0;info='';det='';go('con')}
async function impLeg(){const r=await api('/api/pick?t=leg');if(!r.names||!r.names.length)return;const x=await (await fetch('/api/importar',{method:'POST',body:JSON.stringify({paths:r.names})})).json();alert(x.n+' item(ns) importado(s) em Legendas.')}

/* ---------- progresso e console ---------- */
async function tick(){try{const d=await api('/api/log?from='+from);from=d.total;const l=$('#log');
for(const t of asArr(d.lines)){const m=t.match(/Progres+o?:\s*(\d+)%|\((\d+)%\)/);
if(m){const p=m[1]||m[2];$('#pg').style.width=p+'%';if(t[0]=='['){info='Baixando: '+p+'%';const v=t.match(/DL:(\S+)/),e=t.match(/ETA:([^\s\]]+)/);det=(v?v[1]+'/s':'')+(e?' · '+e[1]:'')}else{info='Juntando: '+p+'%';det=''}continue}
if(/^\s*(\*\*\* Download Progress|=+\s*$|-+\s*$|FILE:|$)/.test(t))continue;
let c='#ccc',x=t;const i=t.indexOf('|');if(i>0&&C[t.slice(0,i)]){c=C[t.slice(0,i)];x=t.slice(i+1)}else if(i==0)x=t.slice(1);const s=document.createElement('div');s.style.color=c;s.textContent=x;l.appendChild(s)}
if(asArr(d.lines).length)l.scrollTop=l.scrollHeight;if(busy&&!d.running){load();$('#pg').style.width='0';info='';det=''}busy=d.running;
$('#dot').className='dot'+(busy?' run':'');$('#st').textContent=busy?(info||'Trabalhando...'):'Pronto';$('#st2').textContent=busy?det:'';upPlay();$('#stop').style.display=busy?'':'none';document.querySelectorAll('.act').forEach(b=>b.disabled=busy)}catch(e){}}
window.onerror=m=>{$('#er').textContent='Erro: '+m};addEventListener('unhandledrejection',e=>{$('#er').textContent='Erro: '+((e.reason&&e.reason.message)||e.reason)});
setInterval(tick,700);setInterval(()=>fetch('/api/ping'),3000);fetch('/api/ping');load();upPlay();
</script><script>
/* Presentation only. Original launcher functions and endpoints remain intact. */
const SAGA_ART=[['1','Romance Dawn'],['12','Alabasta'],['14','Skypiea'],['17','Enies Lobby'],['19','Thriller Bark'],['23','Marineford'],['26','Fishman Island'],['28','Dressrosa'],['30','Whole Cake Island'],['32','Wano'],['33','Egghead']];
const SAGA_NAMES=['East Blue','Alabasta','Skypiea','Water Seven','Thriller Bark','Marineford','Fish-Man Island','Dressrosa','Whole Cake Island','Wano','Saga Final'];
function homeSagas(){const shelf=document.querySelector('#home-sagas');shelf.innerHTML=SAGAS.map((g,i)=>{const art=SAGA_ART[i],n=g.a.reduce((t,x)=>t+arcCount(x.q),0),src=IMG+encodeURIComponent(art[0]+' - '+art[1]+'.png');return `<button class="saga-card" onclick="go('dl');abrirSaga(${i})" aria-label="Explorar saga ${SAGA_NAMES[i]}"><div class="saga-poster"><img loading="lazy" src="${src}" alt="${SAGA_NAMES[i]}" referrerpolicy="no-referrer" onerror="this.onerror=null;this.src=document.querySelector('.hero-art').src"><div class="poster-gradient"></div><span class="poster-tag${n?' available':''}">${n?'✓ NO SEU PC':'SAGA '+String(i+1).padStart(2,'0')}</span><span class="poster-label">${SAGA_NAMES[i]}</span></div><span class="saga-name">${SAGA_NAMES[i]}</span><span class="saga-sub">${g.a.length} ${g.a.length===1?'arco':'arcos'} <span style="opacity:.5">·</span> ${n?n+' no seu PC':'Explore a saga'}</span></button>`}).join('')}
const originalDraw=draw;draw=function(d){originalDraw(d);homeSagas()};
const originalGo=go;go=function(p){originalGo(p);document.querySelector('#page-name').textContent=({home:'Início',eps:'Episódios',dl:'Baixar',con:'Console'})[p];document.querySelector('.pages').scrollTop=0};
const originalReq=req;req=async function(){await originalReq();try{const r=await api('/api/req');[['ffmpeg',r.ffmpeg],['aria',r.aria],['mkv',r.mkv]].forEach(([id,ok])=>{const el=document.querySelector('#plugin-'+id);el.classList.toggle('ready',!!ok);el.innerHTML='<i></i>'+(ok?'Instalado':'Não instalado')})}catch(e){document.querySelectorAll('.plugin-state').forEach(el=>{el.classList.remove('ready');el.innerHTML='<i></i>Indisponível'})}};
function shelfMove(dir){const el=document.querySelector('#home-sagas');el.scrollBy({left:dir*el.clientWidth*.8,behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'})}
function globalSearch(){
  const q=document.querySelector('#global-q').value.trim();
  if(document.querySelector('#eps').classList.contains('on')){
    document.querySelector('#eq').value=q;
    if(ES.v==='eps')drawList();
    else{eRefresh();const grid=document.querySelector(ES.v==='arcs'?'#eagrid':'#ecgrid');grid.querySelectorAll('.card').forEach(el=>{el.hidden=!el.textContent.toLowerCase().includes(q.toLowerCase())})}
    return;
  }
  document.querySelector('#bq').value=q;
  if(!document.querySelector('#dl').classList.contains('on'))go('dl');
  if(q)buscarTxt();
}
function clearConsole(){document.querySelector('#log').textContent=''}
function showInfo(){document.querySelector('#about-dialog').showModal()}
addEventListener('keydown',e=>{if((e.ctrlKey||e.metaKey)&&e.key==='k'){e.preventDefault();document.querySelector('#global-q').focus()}});
homeSagas();req();

/* Presentation adapters: keep the original filtering, selection and endpoints. */
function decorateRows(id){
 const list=document.querySelector(id);
 list.querySelectorAll('.ep').forEach(row=>{
  const title=row.querySelector('span');if(!title)return;
  const text=[...title.childNodes].filter(n=>n.nodeType===3).map(n=>n.textContent).join('').trim();
  if(!text)return;
  const parsed=parseEp(text),num=parsed.num;
  const known=SAGAS.flatMap(g=>g.a).find(a=>a.q.split('|').some(q=>nz(q)===parsed.arc));const arc=known?known.n:parsed.arc;
  const copy=document.createElement('span');copy.className='episode-copy';
  const name=document.createElement('strong');name.textContent=row.classList.contains('pkh')?text:(arc||text)+(num?' · Episódio '+String(num).padStart(2,'0'):'');
  const file=document.createElement('small');file.className='episode-file';file.textContent=text;file.title=text;
  copy.append(name,file);
  [...title.childNodes].filter(n=>n.nodeType===3).forEach(n=>n.remove());
  const tile=document.createElement('span');tile.className='episode-number';tile.textContent=row.classList.contains('pkh')?'▤':num?String(num).padStart(2,'0'):'▶';
  title.append(tile,copy);
 });
}
const baseDrawList=drawList;drawList=function(){baseDrawList();decorateRows('#list');updateNavigation();document.querySelectorAll('#fchips button').forEach(b=>b.setAttribute('aria-pressed',b.classList.contains('on')))};
const baseRender=render;render=function(){baseRender();decorateRows('#bres');updateNavigation()};
/* Contextual navigation delegates every action to the original view functions. */
function downloadView(){return document.querySelector('#darc').style.display!=='none'?'eps':document.querySelector('#dsaga').style.display!=='none'?'arcs':'sagas'}
function launcherBack(section){
 if(section==='eps'){if(ES.v==='eps')eVoltar();else eView('sagas')}
 else{if(downloadView()==='eps')voltar();else viewSet('sagas')}
}
function updateNavigation(){
 const section=document.querySelector('.page.on')?.id||'home';
 const label=({home:'Início',eps:'Episódios',dl:'Baixar',con:'Console'})[section];
 const trail=[{label:'Sua aventura',action:()=>go('home')}];
 const view=section==='eps'?ES.v:section==='dl'?downloadView():'sagas';
 trail.push({label,action:view!=='sagas'?()=>section==='eps'?eView('sagas'):viewSet('sagas'):null});
 if((section==='eps'||section==='dl')&&view!=='sagas'){
  const i=section==='eps'?ES.i:CUR,g=SAGAS[i];
  const isWhole=section==='eps'?ES.j<0:ARCJ<0;
  if(g)trail.push({label:g.n,action:view==='eps'&&!isWhole?()=>section==='eps'?eSaga(i):abrirSaga(i):null});
  if(view==='eps'){
   const title=document.querySelector(section==='eps'?'#eatit':'#atit').textContent;
   if(!g||title!==g.n)trail.push({label:title,action:null});
  }
 }
 const nav=document.querySelector('.breadcrumb');nav.replaceChildren();
 trail.forEach((item,i)=>{
  if(i){const sep=document.createElement('span');sep.textContent='/';sep.setAttribute('aria-hidden','true');nav.append(sep)}
  const el=document.createElement(item.action?'button':'b');el.textContent=item.label;
  if(item.action)el.onclick=item.action;else if(i===trail.length-1)el.setAttribute('aria-current','page');
  if(i===1)el.id='page-name';nav.append(el);
 });
 document.querySelectorAll('.title-back').forEach(b=>{b.hidden=view==='sagas'||!b.closest('#'+section)});
}
const baseEView=eView;eView=function(v){baseEView(v);updateNavigation()};
const baseViewSet=viewSet;viewSet=function(v){baseViewSet(v);updateNavigation()};
const styledGo=go;go=function(p){styledGo(p);const input=document.querySelector('#global-q');input.value='';input.placeholder=p==='eps'?'Buscar nos meus episódios...':'Buscar saga, episódio ou link...';input.setAttribute('aria-label',p==='eps'?'Buscar nos meus episódios':'Buscar saga, episódio ou link');document.querySelector('#eq').value='';updateNavigation()};
document.querySelector('#global-q').addEventListener('input',()=>{if(document.querySelector('#eps').classList.contains('on'))globalSearch()});

updateNavigation();

/* v1.2.0: conexão estável, erros legíveis e "onde você parou". Mantém funções e rotas originais. */

/* ---------- conexão com o servidor local ---------- */
const rawFetch=window.fetch.bind(window);
let netFail=0,downSince=0;
function showOffline(on){
 const el=$('#offline');if(!el)return;
 el.hidden=!on;if(!on)return;
 const long=Date.now()-downSince>25000;
 $('#offline-msg').textContent=long
  ?'O launcher parece ter sido encerrado. Feche esta janela e abra o launcher de novo. Se havia um download em andamento, ele pode ter sido interrompido.'
  :'Tentando reconectar...';
}
window.fetch=async function(input,opt){
 const url=typeof input==='string'?input:(input&&input.url)||'';
 const isPing=url.includes('/api/ping');
 let r;
 try{r=await rawFetch(input,opt)}
 catch(e){
  if(!(e instanceof TypeError))throw e;
  if(!downSince)downSince=Date.now();
  netFail++;if(netFail>=3)showOffline(true);
  if(isPing)return new Response('{}',{status:503});
  throw new Error('Sem resposta do launcher. Se a janela perdeu a conexão, feche e abra o launcher de novo.');
 }
 if(isPing&&r.ok){
  if(netFail>=3){showOffline(false);load()}
  netFail=0;downSince=0;
 }
 if(r.status===500){
  let m='Erro interno do launcher.';
  try{const j=await r.clone().json();if(j&&j.erro)m=j.erro}catch(_){}
  throw new Error(m);
 }
 return r;
};
/* O motivo do erro some sozinho depois de alguns segundos. */
{const er=$('#er');let tm;new MutationObserver(()=>{clearTimeout(tm);if(er.textContent)tm=setTimeout(()=>{er.textContent=''},12000)}).observe(er,{childList:true,characterData:true,subtree:true})}
/* Avisa o servidor quando a janela é fechada, para ele encerrar na hora certa. */
addEventListener('pagehide',()=>{if(window.LAUNCHER_PREVIEW)return;try{navigator.sendBeacon('/api/bye','x')}catch(e){}});

function toast(msg,bad){
 const el=document.createElement('div');el.className='toast'+(bad?' bad':'');el.textContent=msg;document.body.append(el);
 setTimeout(()=>el.remove(),bad?7000:4000);
}

/* ---------- onde você parou ---------- */
let PROG={pos:null,hide:false};
const posOf=n=>{const a=epArc(n);if(!a)return null;return{i:a[0],j:a[1],n:parseEp(n).num||0}};
const posCmp=(a,b)=>a.i-b.i||a.j-b.j||a.n-b.n;
function epState(n){
 if(!PROG.pos)return '';
 const p=posOf(n);if(!p)return '';
 const c=posCmp(p,PROG.pos);
 return c<0?'seen':c===0?'now':'';
}
const isSeen=n=>epState(n)==='seen';
const hasPos=()=>!!(PROG.pos&&SAGAS[PROG.pos.i]&&SAGAS[PROG.pos.i].a[PROG.pos.j]);
const progLabel=p=>SAGAS[p.i].a[p.j].n+' · Episódio '+p.n;

async function progLoad(){
 try{const r=await api('/api/progress');if(r&&typeof r==='object'){PROG.pos=r.pos||null;PROG.hide=!!r.hide}}catch(e){}
 progRefreshAll();
}
async function progPersist(){
 try{await fetch('/api/progress',{method:'POST',body:JSON.stringify({pos:PROG.pos,hide:PROG.hide})})}
 catch(e){toast('Não consegui salvar o progresso: '+e.message,true)}
}
function progRefreshAll(){progUi();eRefresh();if(BR&&BR.length)render()}

function progUi(){
 const has=hasPos();
 const seenLocal=has?EPS.filter(e=>isSeen(e.n)).length:0;
 const hidden=document.querySelectorAll('#bres .ep.seen').length;
 const pill=$('#prog-pill');
 if(pill){pill.classList.toggle('set',has);$('#prog-pill-text').textContent=has?progLabel(PROG.pos):'Onde você parou?'}
 document.body.classList.toggle('hide-seen',!!(PROG.hide&&has));
 document.querySelectorAll('[data-hide-seen]').forEach(c=>{c.checked=!!PROG.hide;c.disabled=!has});
 document.querySelectorAll('[data-hide-count]').forEach(el=>{
  el.textContent=!has?'Defina onde você parou primeiro':PROG.hide?hidden+' oculto(s) nesta lista':'Esconder o que você já viu';
 });
 document.querySelectorAll('[data-del-seen]').forEach(b=>{b.disabled=!seenLocal;b.textContent='Excluir assistidos'+(seenLocal?' ('+seenLocal+')':'')});
}
/* "Saga inteira" fica no cabeçalho da página e só aparece na lista de arcos de uma saga. */
function syncHeaderButtons(){
 const e=$('#eps-saga-btn'),d=$('#dl-saga-btn');
 if(e)e.hidden=ES.v!=='arcs';
 if(d)d.hidden=downloadView()!=='arcs';
}
const _updateNavigation=updateNavigation;updateNavigation=function(){_updateNavigation();syncHeaderButtons()};
syncHeaderButtons();

function progOpen(){
 const sel=$('#prog-arc');
 sel.innerHTML=SAGAS.map((g,i)=>'<optgroup label="'+esc(g.n)+'">'+g.a.map((x,j)=>'<option value="'+i+'|'+j+'">'+esc(x.n)+'</option>').join('')+'</optgroup>').join('');
 const p=hasPos()?PROG.pos:{i:0,j:0,n:1};
 sel.value=p.i+'|'+p.j;$('#prog-ep').value=p.n||1;$('#prog-hide').checked=!!PROG.hide;
 $('#prog-dialog').showModal();
}
function progSaveDialog(){
 const [i,j]=$('#prog-arc').value.split('|').map(Number);
 const n=Math.max(1,Math.min(999,parseInt($('#prog-ep').value,10)||1));
 PROG.pos={i,j,n};PROG.hide=$('#prog-hide').checked;
 if(PROG.hide)dropSeenSelection();
 $('#prog-dialog').close();progPersist();progRefreshAll();
}
function progClear(){PROG.pos=null;$('#prog-dialog').close();progPersist();progRefreshAll()}
function progHide(v){PROG.hide=!!v;if(v)dropSeenSelection();progPersist();progRefreshAll()}
function progHere(n){
 const p=posOf(n);
 if(!p){toast('Não consegui identificar o arco deste episódio.',true);return}
 PROG.pos=p;progPersist();progRefreshAll();
 toast('Marcado: você está em '+progLabel(p)+'.');
}

/* O que já foi assistido nunca vem marcado para baixar. */
function dropSeenSelection(){
 SEL=new Set([...SEL].filter(t=>!isSeen(t)));
 BR.forEach(x=>{const p=PK[x.t];if(x.pack&&p&&p.files&&p.sel)p.files.forEach(f=>{if(isSeen(f.n))p.sel.delete(f.i)})});
 bcont();
}
const _marcar=marcar;
marcar=function(m){
 if(m!=='novo'||!hasPos())return _marcar(m);
 SEL=new Set(BR.filter(x=>!x.pack&&x.st==='novo'&&!isSeen(x.t)).map(x=>x.t));
 BR.forEach(x=>{const p=PK[x.t];if(x.pack&&p&&p.files)p.sel=new Set(p.files.filter(f=>f.st==='novo'&&!isSeen(f.n)).map(f=>f.i))});
 render();
};
function seedPacks(){
 if(!hasPos())return;
 Object.values(PK).forEach(p=>{
  if(!p||!p.files||!p.sel||p._seen)return;
  p._seen=1;p.files.forEach(f=>{if(isSeen(f.n))p.sel.delete(f.i)});
 });
}

/* ---------- marcas nas listas ---------- */
const ICO_PIN='<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 21s-7-6.2-7-11a7 7 0 0 1 14 0c0 4.8-7 11-7 11Z"/><circle cx="12" cy="10" r="2.5"/></svg>';
const ICO_TRASH='<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/></svg>';
function markRows(sel,actions){
 document.querySelectorAll(sel+' .ep').forEach(row=>{
  if(row.classList.contains('pkh')||row.dataset.m)return;
  const f=row.querySelector('.episode-file');if(!f)return;
  const name=f.textContent;row.dataset.m='1';row.dataset.n=name;
  const st=epState(name);
  row.classList.toggle('seen',st==='seen');row.classList.toggle('now',st==='now');
  if(st){
   const tag=document.createElement('span');tag.className='chip '+st;tag.textContent=st==='seen'?'Já assistido':'Assistindo';
   const old=row.querySelector('.chip.nw');
   if(old)old.replaceWith(tag);
   else{const c=row.querySelector('.chip');if(c)c.before(tag);else row.append(tag)}
  }
  if(actions){
   const box=document.createElement('span');box.className='row-actions';
   box.innerHTML='<button type="button" class="here" title="Estou assistindo este episódio" aria-label="Marcar como onde parei">'+ICO_PIN+'</button><button type="button" class="del" title="Mover para a Lixeira" aria-label="Excluir episódio">'+ICO_TRASH+'</button>';
   box.querySelector('.here').onclick=()=>progHere(name);
   box.querySelector('.del').onclick=()=>delEps([name]);
   row.append(box);
  }
 });
}
const _draw2=draw;draw=function(d){_draw2(d);progUi()};
const _drawList2=drawList;drawList=function(){_drawList2();markRows('#list',true);progUi()};
const _render2=render;render=function(){seedPacks();_render2();markRows('#bres',false);progUi()};

/* ---------- excluir episódios (vão para a Lixeira do Windows) ---------- */
async function delEps(names){
 names=[...new Set(names)];if(!names.length)return;
 const msg=names.length===1
  ?'Mover este episódio para a Lixeira?\n\n'+names[0]
  :'Mover '+names.length+' episódios já assistidos para a Lixeira do Windows?';
 if(!confirm(msg+'\n\nEles continuam na Lixeira até você esvaziá-la.'))return;
 try{
  const r=await (await fetch('/api/excluir',{method:'POST',body:JSON.stringify({names})})).json();
  const falhas=asArr(r.falhas);
  if(r.ok)toast(r.ok+' episódio(s) enviado(s) para a Lixeira.');
  if(falhas.length)toast('Não consegui excluir '+falhas.length+': '+falhas[0].erro,true);
 }catch(e){toast('Não consegui excluir: '+e.message,true)}
 load();
}
function delSeen(){delEps(EPS.filter(e=>isSeen(e.n)).map(e=>e.n))}

progLoad();

</script><dialog id="about-dialog" style="background:var(--surface);color:var(--foreground);border:1px solid var(--border);border-radius:12px;padding:30px;max-width:420px;width:calc(100% - 40px);margin:auto"><h2 style="font-size:22px;margin-bottom:15px">Uma jornada, no seu ritmo.</h2><p style="font-size:13px;line-height:1.8;color:var(--muted)">O One Pace é um projeto de fãs que reestrutura One Piece para acompanhar o ritmo do mangá. Este launcher reúne seus episódios, downloads e preparação de legendas PT-BR, usando o PowerShell local no Windows.</p><p style="font-size:11px;line-height:1.8;color:var(--muted);margin-top:15px">As legendas .ass ou .zip são importadas separadamente. Baixe apenas conteúdo que você tem autorização para usar. Este launcher não é afiliado aos detentores de One Piece.</p><form method="dialog" style="margin-top:20px"><button class="b">Entendi, vamos zarpar</button></form></dialog><dialog id="prog-dialog" class="launcher-dialog"><h2>Onde você parou?</h2><p>Escolha o arco e o episódio que você está assistindo agora. Tudo o que vem antes conta como já assistido: aparece marcado na aba Baixar e pode ser excluído da aba Episódios.</p><label>ARCO<select id="prog-arc"></select></label><label>EPISÓDIO<input id="prog-ep" type="number" min="1" max="999" value="1"></label><label class="prog-check"><input type="checkbox" id="prog-hide"> Ocultar já assistidos na aba Baixar</label><div class="dialog-actions"><button class="gb" type="button" onclick="progClear()">Limpar</button><button class="gb" type="button" onclick="document.querySelector('#prog-dialog').close()">Cancelar</button><button class="b" type="button" onclick="progSaveDialog()">Salvar</button></div></dialog></body></html>
'@

$script:Log = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
$script:Job = $null

$cacheDir = if (Test-Path -LiteralPath (Join-Path $base 'Legendas')) { Join-Path $base 'Legendas' } else { $base }
$cacheFile = Join-Path $cacheDir 'onepace-cache.json'
$cacheAntigo = Join-Path $base 'onepace-cache.json'
if (($cacheDir -ne $base) -and (Test-Path -LiteralPath $cacheAntigo) -and -not (Test-Path -LiteralPath $cacheFile)) { try { Move-Item -LiteralPath $cacheAntigo -Destination $cacheFile -Force } catch {} }
$script:CachePT = @{}
if (Test-Path -LiteralPath $cacheFile) {
    try { foreach ($pr in (Get-Content -LiteralPath $cacheFile -Raw | ConvertFrom-Json).PSObject.Properties) { $script:CachePT[$pr.Name] = [bool]$pr.Value } } catch {}
}
if (-not (Test-Path -LiteralPath $cacheFile)) { try { Set-Content -LiteralPath $cacheFile -Value '{}' -Encoding UTF8 } catch {} }
Set-Oculto $cacheFile $true

function Test-SubPTBR {
    param($Lang, $Title)
    $l = ([string]$Lang).Trim().ToLower(); $t = ([string]$Title).Trim().ToLower()
    # Portugues de Portugal nao conta
    if ($l -match '^(pt-pt|ptp|pt_pt)$' -or $t -match 'portugal|pt-pt|europe') { return $false }
    if ($l -match '^(pt-br|pt_br|ptb|pob)$') { return $true }
    if ($t -match 'pt-?br|brazil|brasil|portugu') { return $true }
    if ($l -match '^(por|pt)$') { return $true }
    return $false
}

# Retorna $null se o ffprobe falhar; senao, a lista de legendas embutidas (idx, lang, title, pt).
function Get-SubsInfo {
    param([string]$Ffprobe, [string]$Arquivo)
    try {
        $json = (& $Ffprobe -v error -select_streams s -show_entries 'stream=index:stream_tags=language,title:stream_disposition=default' -of json $Arquivo 2>$null) -join ''
        if (-not $json) { return $null }
        $o = $json | ConvertFrom-Json
        $lista = @()
        foreach ($s in @($o.streams)) {
            $lang = ''; $tit = ''
            if ($s.tags) { $lang = [string]$s.tags.language; $tit = [string]$s.tags.title }
            $lista += [pscustomobject]@{ idx = [int]$s.index; lang = $lang; title = $tit; pt = (Test-SubPTBR $lang $tit); padrao = ([int]$s.disposition.default -eq 1) }
        }
        return ,$lista
    } catch { return $null }
}

function Get-Episodios {
    $ass = @(); $pl = Join-Path $base 'Legendas'
    if (Test-Path -LiteralPath $pl) { $ass = @(Get-ChildItem -LiteralPath $pl -Recurse -File | Where-Object { $_.Extension -eq '.ass' }) }
    $r = @(); $novo = @{}; $mudou = $false; $sondados = 0; $resto = 0
    foreach ($v in @(Get-Mkvs)) {
        $k = 'v2|' + $v.Name + '|' + $v.Length + '|' + $v.LastWriteTimeUtc.Ticks
        if (-not $script:CachePT.ContainsKey($k)) {
            if ($sondados -ge 4) { $resto++; $r += [pscustomobject]@{ n = $v.Name; s = 'chk' }; continue }
            $sondados++
            $ffprobe = Find-Tool-Local 'ffprobe.exe'
            if ($ffprobe) {
                $info = Get-SubsInfo $ffprobe $v.FullName
                if ($null -ne $info) {
                    $script:CachePT[$k] = (@($info | Where-Object { $_.pt }).Count -gt 0)
                    $mudou = $true
                }
            }
            # Sem ffprobe (ou se a leitura falhar), nao grava no cache: a analise sera refeita depois.
        }
        $novo[$k] = [bool]$script:CachePT[$k]
        $a = @($ass | Where-Object { $b = $_.BaseName; $n = $v.Name; $n.Contains(' ' + $b + ' [') -or $n.Contains(' ' + $b + ' - ') -or $n.EndsWith(' ' + $b + '.mkv') }).Count -gt 0
        $s = if ($novo[$k]) { 'ok' } elseif ($a) { 'pend' } else { 'nosub' }
        $r += [pscustomobject]@{ n = $v.Name; s = $s }
    }
    if ($mudou -or ($resto -eq 0 -and $novo.Count -ne $script:CachePT.Count)) {
        if ($resto -eq 0) { $script:CachePT = $novo }
        try { Set-Oculto $cacheFile $false; $script:CachePT | ConvertTo-Json -Compress | Set-Content -LiteralPath $cacheFile -Encoding UTF8; Set-Oculto $cacheFile $true } catch {}
    }
    $f = 0; $fd = Join-Path $base 'Fontes'
    if (Test-Path -LiteralPath $fd) { $f = @(Get-ChildItem -LiteralPath $fd -File).Count }
    return @{ eps = $r; fontes = $f; resto = $resto }
}

function Update-Path {
    $sistema = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $usuario = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = [Environment]::ExpandEnvironmentVariables(($sistema + ';' + $usuario))
    if ($env:LOCALAPPDATA) {
        $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
        if ((Test-Path -LiteralPath $links) -and (($env:Path -split ';') -notcontains $links)) { $env:Path += ';' + $links }
    }
}

function Find-Tool-Local([string]$Nome) {
    $nomes = @()
    if ($Nome -in @('mkvmerge.exe', 'mkvextract.exe', 'mkvpropedit.exe')) { $nomes += 'C:\Program Files\MKVToolNix'; $nomes += 'C:\Program Files (x86)\MKVToolNix' }
    if ($env:LOCALAPPDATA) {
        $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
        $p = Join-Path $links $Nome
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
        $pacotes = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $pacotes) {
            $prefixo = if ($Nome -in @('ffmpeg.exe','ffprobe.exe')) { 'Gyan.FFmpeg' } elseif ($Nome -eq 'aria2c.exe') { 'aria2.aria2' } elseif ($Nome -in @('mkvmerge.exe','mkvextract.exe','mkvpropedit.exe')) { 'MoritzBunkus.MKVToolNix' } else { '' }
            if ($prefixo) {
                foreach ($d in @(Get-ChildItem -LiteralPath $pacotes -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like ($prefixo + '*') })) {
                    $f = Get-ChildItem -LiteralPath $d.FullName -Filter $Nome -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($f) { return $f.FullName }
                }
            }
        }
    }
    foreach ($dir in $nomes) { $p = Join-Path $dir $Nome; if (Test-Path -LiteralPath $p -PathType Leaf) { return $p } }
    $c = Get-Command $Nome -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { if ($c.Source) { return $c.Source }; if ($c.Path) { return $c.Path } }
    return $null
}

function Start-Tarefa([string]$Cmd, [hashtable]$Vars = @{}) {
    Update-Path
    $script:pastaVideos = Get-PastaVideos
    if ($script:Job -and -not $script:Job.H.IsCompleted) { return $false }
    $script:Log.Clear()
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('base', $base)
    $rs.SessionStateProxy.SetVariable('pastaVideos', $pastaVideos)
    $rs.SessionStateProxy.SetVariable('Log', $script:Log)
    foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($Funcoes + "`ntry { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}`nSet-Location -LiteralPath `$base`n& { $Cmd } *>&1 | ForEach-Object { [void]`$Log.Add([string]`$_) }")
    $script:Job = @{ PS = $ps; H = $ps.BeginInvoke() }
    return $true
}

function Log-Erro([string]$m) { try { Add-Content -LiteralPath (Join-Path $cacheDir 'onepace-log.txt') -Value ((Get-Date -Format 's') + ' ' + $m) } catch {} }

function Read-Body($ctx) { (New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json }

function Norm-Txt([string]$x) { return (($x.ToLower()) -replace '[^a-z0-9]', '') }

function Buscar-Nyaa([string]$Termo, [bool]$Packs = $true) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $locais = @(Get-Mkvs | ForEach-Object { $_.Name })
    # 1a busca: "one pace <arco>" (episodios e packs de arco, ex.: "[One Pace][603-653] Fishman Island [720p]").
    # 2a busca: "<arco> paced" (packs sem o prefixo [One Pace], ex.: "Onigashima Paced - Full Batch").
    # 3a busca (so se nada foi achado): so o nome do arco.
    $buscas = New-Object System.Collections.ArrayList
    [void]$buscas.Add('one pace ' + $Termo)
    if ($Packs) { [void]$buscas.Add($Termo + ' paced') }
    $lista = @(); $falhas = 0; $feitas = 0; $nt = Norm-Txt $Termo
    if (-not $script:Dbg) { $script:Dbg = New-Object System.Collections.ArrayList }
    for ($n = 0; $n -lt $buscas.Count; $n++) {
        $busca = $buscas[$n]
        try {
            # o RSS do Nyaa devolve no maximo 75 itens por pagina: le ate 4 paginas enquanto vier cheia
            $itens = @()
            for ($pg = 1; $pg -le 4; $pg++) {
                $u = 'https://nyaa.si/?page=rss&c=0_0&f=0&p=' + $pg + '&q=' + [uri]::EscapeDataString($busca)
                $xml = [xml](Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25).Content
                $pi = @($xml.rss.channel.item)
                $itens += $pi
                if ($pi.Count -lt 75) { break }
            }
            $feitas++
            $total = $itens.Count; $aceitos0 = $lista.Count
        } catch { $falhas++; if ($falhas -ge $buscas.Count -and $feitas -eq 0) { throw }; continue }
        $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
        $ns.AddNamespace('nyaa', 'https://nyaa.si/xmlns/nyaa')
        foreach ($i in $itens) {
            $t = [string]$i.title; $pack = $false
            $defunct = [bool]($t -match '(?i)\(defunct\)')
            if ($t.StartsWith('[One Pace]')) {
                # episodio: "... Water Seven 05 [1080p]" ou termina em .mkv; o resto (arco inteiro) e pack
                $ep = ($t -match '(?i)\.mkv$') -or ($t -match '(?i)\s\d{1,2}(\s+(extended|alternate))?\s*\[\d{3,4}p\]')
                if (-not $ep) { $pack = $true }
                if (-not (Norm-Txt $t).Contains($nt)) { continue }
            } else {
                if ((Norm-Txt $t).Contains($nt) -and $t -match '(?i)\b(paced|batch|pack)\b') { $pack = $true } else { continue }
            }
            $id = 0; if ([string]$i.link -match '/download/(\d+)\.torrent') { $id = [int]$matches[1] }
            $seed = 0; try { $seed = [int]$i.SelectSingleNode('nyaa:seeders', $ns).InnerText } catch { }
            $lista += [pscustomobject]@{
                t = $t; u = [string]$i.link; id = $id; pack = $pack; seed = $seed; defunct = $defunct
                sz = $i.SelectSingleNode('nyaa:size', $ns).InnerText
                se = [string]$seed
                k  = ($t -replace '\[[0-9A-Fa-f]{8}\]', '' -replace '\.mkv$', '' -replace '\s*\(\d+\)\s*$', '').Trim()
            }
        }
        [void]$script:Dbg.Add(('{0} => {1} no Nyaa, {2} aceitos' -f $busca, $total, ($lista.Count - $aceitos0)))
        if ($n -eq $buscas.Count - 1 -and $lista.Count -eq 0 -and $buscas.Count -lt 4) {
            # nada achado: tenta so o nome do arco e depois so a palavra mais longa dele
            if ($buscas.Count -lt 3) { [void]$buscas.Add($Termo) }
            else { $pal = ($Termo -split '[^A-Za-z0-9]+' | Sort-Object Length -Descending | Select-Object -First 1); if ($pal.Length -ge 4) { [void]$buscas.Add('one pace ' + $pal); $nt = Norm-Txt $pal } }
        }
    }
    # versoes V2 nunca entram na lista de episodios (o usuario nao quer V2)
    $semV2 = @($lista | Where-Object { -not ($_.t -match '(?i)\bv\d\b') })
    # Pacotes "(Defunct)" nunca sao removidos por causa de episodio solto ativo:
    # o usuario quer ver o pack (ex.: [1-7] Romance Dawn [1080p]) mesmo quando
    # ha episodio solto do mesmo arco. Remove apenas episodios soltos defunct
    # quando existe episodio solto ativo.
    $ativos = @($semV2 | Where-Object { -not $_.defunct })
    $soltoAtivo = @($ativos | Where-Object { -not $_.pack }).Count
    if ($soltoAtivo -gt 0) {
        $lista = @($semV2 | Where-Object { $_.pack -or -not $_.defunct })
    } else {
        $lista = $semV2
    }
    $final = foreach ($g in ($lista | Group-Object k)) {
        $x = $g.Group | Sort-Object @{ e = 'seed'; Descending = $true }, @{ e = 'id'; Descending = $true } | Select-Object -First 1
        $st = 'novo'
        if ($locais -contains $x.t) { $st = 'ok' }
        elseif (@($locais | Where-Object { ($_ -replace '\[[0-9A-Fa-f]{8}\]', '' -replace '\.mkv$', '') -eq $x.k }).Count) { $st = 'pend' }
        [pscustomobject]@{ t = $x.t; u = $x.u; sz = $x.sz; se = $x.se; k = $x.k; st = $st; pack = $x.pack; defunct = $x.defunct }
    }
    return @($final)
}

function Buscar-Multi([string]$Termos, [bool]$ForcaPacks = $true) {
    $termos = @($Termos -split '\|' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $comPacks = ($termos.Count -le 3) -and $ForcaPacks   # saga inteira (muitos arcos): so episodios, para nao demorar
    $todos = @(); $erro = $null; $script:Dbg = New-Object System.Collections.ArrayList
    foreach ($t in $termos) {
        try { $todos += @(Buscar-Nyaa $t $comPacks) } catch { $erro = $_ }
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

# Lista os arquivos de um torrent (do Nyaa ou magnet) para a pessoa escolher quais baixar.
function Get-TorrentFiles([string]$Fonte) {
    Update-Path
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
    $aria = (Get-Command aria2c.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $aria) { throw 'aria2 nao encontrado. Use Instalar requisitos (aba Inicio).' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $dir = Join-Path $env:TEMP 'onepace-torrents'
    New-Item -ItemType Directory -Force $dir | Out-Null
    if ($Fonte -match '^https://nyaa\.si/download/(\d+)\.torrent$') {
        $tf = Join-Path $dir ($matches[1] + '.torrent')
        if (-not (Test-Path -LiteralPath $tf)) {
            try { Invoke-WebRequest -Uri $Fonte -OutFile $tf -UseBasicParsing -TimeoutSec 30 }
            catch { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue; throw }
        }
    } elseif ($Fonte -match '^magnet:\?[^\s"]+$' -and $Fonte -match '(?i)btih:([0-9a-z]{32,40})') {
        $ih = $matches[1].ToLower()
        $tf = Join-Path $dir ($ih + '.torrent')
        if (-not (Test-Path -LiteralPath $tf)) {
            $tmp = Join-Path $dir ('meta_' + $ih)
            New-Item -ItemType Directory -Force $tmp | Out-Null
            $args2 = '--bt-metadata-only=true --bt-save-metadata=true --follow-torrent=false --dir="' + $tmp + '" "' + $Fonte + '"'
            $p = Start-Process -FilePath $aria -ArgumentList $args2 -PassThru -WindowStyle Hidden
            if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; throw 'Tempo esgotado buscando os dados do magnet (sem seeds?).' }
            $m = @(Get-ChildItem -LiteralPath $tmp -Filter '*.torrent' -ErrorAction SilentlyContinue) | Select-Object -First 1
            if (-not $m) { throw 'Nao consegui obter a lista de arquivos do magnet.' }
            Move-Item -LiteralPath $m.FullName -Destination $tf -Force
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    } else { throw 'Link invalido: use um link do Nyaa ou um magnet.' }

    $locais = @(Get-Mkvs | ForEach-Object { $_.Name })
    $files = @(); $cur = $null
    foreach ($ln in @(& $aria -S $tf 2>$null)) {
        $ln = [string]$ln
        if ($ln -match '^\s*(\d+)\|(.+)$') {
            $p = ($matches[2].Trim() -replace '^\./', '')
            $cur = [pscustomobject]@{ i = [int]$matches[1]; p = $p; n = ($p -split '/')[-1]; sz = ''; st = 'novo' }
            $files += $cur
        } elseif ($cur -and $ln -match '^\s*\|\s*(\S+)') { $cur.sz = $matches[1]; $cur = $null }
    }
    $vid = @($files | Where-Object { $_.n -match '\.(mkv|mp4)$' })
    $root = ''
    if ($vid.Count -and $vid[0].p.Contains('/')) { $root = ($vid[0].p -split '/')[0] }
    foreach ($f in $vid) { if ($locais -contains $f.n) { $f.st = 'ok' } }
    return @{ tf = $tf; root = $root; files = @($vid) }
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

$last = Get-Date; $seen = $false; $script:ByeAt = $null; $prevTick = Get-Date
:main while ($true) {
    $t = $listener.GetContextAsync()
    while (-not $t.AsyncWaitHandle.WaitOne(1000)) {
        $agora = Get-Date
        # PC suspenso ou janela travada: o relogio pulou, entao os pings atrasados nao contam
        if (($agora - $prevTick).TotalSeconds -gt 8) { $last = $agora }
        $prevTick = $agora
        $rodando = [bool]($script:Job -and -not $script:Job.H.IsCompleted)
        # A janela avisou que foi fechada (e nao voltou a dar sinal): encerra, parando o que estiver rodando
        if ($seen -and $script:ByeAt -and (($agora - $script:ByeAt).TotalSeconds -gt 10)) {
            if ($rodando) {
                try { $script:Job.PS.Stop() } catch {}
                Get-Process mkvmerge, mkvextract, aria2c -ErrorAction SilentlyContinue | Stop-Process -Force
                Log-Erro 'JANELA FECHADA com tarefa em andamento: tarefa interrompida'
            }
            break main
        }
        # Nunca encerra por falta de ping enquanto houver download ou juncao rodando
        if ($rodando) { $last = $agora; continue }
        # Sem tarefa: tolera 5 minutos sem ping (janela minimizada, aba em segundo plano)
        if ($seen -and ($agora - $last).TotalSeconds -gt 300) { break main }
    }
    $prevTick = Get-Date
    $ctx = $t.Result; $q = $ctx.Request.QueryString; $sw = [Diagnostics.Stopwatch]::StartNew(); $rota = $ctx.Request.Url.AbsolutePath
    $script:pastaVideos = Get-PastaVideos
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
                $ff = [bool](Find-Tool-Local 'ffprobe.exe')
                $mk = [bool](Find-Tool-Local 'mkvmerge.exe')
                $ar = [bool](Find-Tool-Local 'aria2c.exe')
                Send $ctx (@{ ffmpeg = $ff; mkv = $mk; aria = $ar } | ConvertTo-Json -Compress)
            }
            '/api/buscar' {
                $r = @{ items = @(); erro = ''; dbg = @() }
                try { $r.items = @(Buscar-Multi ([string]$q['q']) ([string]$q['pk'] -ne '0')) } catch { $r.erro = $_.Exception.Message }
                $r.dbg = @($script:Dbg)
                if ($r.items.Count -eq 0) { Log-Erro ('BUSCA vazia | ' + ($r.dbg -join ' ; ') + ' | ' + $r.erro) }
                Send $ctx ($r | ConvertTo-Json -Depth 4 -Compress)
            }
            '/api/pack' {
                $r = @{ erro = ''; files = @(); tf = ''; root = '' }
                try { $b = Read-Body $ctx; $x = Get-TorrentFiles ([string]$b.u); $r.files = @($x.files); $r.tf = $x.tf; $r.root = $x.root }
                catch { $r.erro = $_.Exception.Message; Log-Erro ('PACK | ' + $_.Exception.Message) }
                Send $ctx ($r | ConvertTo-Json -Depth 4 -Compress)
            }
            '/api/baixar' {
                $b = Read-Body $ctx
                $tdir = [IO.Path]::GetFullPath((Join-Path $env:TEMP 'onepace-torrents')) + '\'
                $its = @()
                foreach ($x in @($b.items)) {
                    $u = [string]$x.u
                    if (-not ($u -like 'https://nyaa.si/download/*' -or $u -like 'https://nyaa.si/view/*' -or $u -like 'magnet:?xt=*')) { continue }
                    $o = [pscustomobject]@{ t = [string]$x.t; u = $u; tf = ''; sel = ''; root = '' }
                    $tf = [string]$x.tf
                    if ($tf) {
                        try { $full = [IO.Path]::GetFullPath($tf) } catch { $full = '' }
                        if ($full.StartsWith($tdir, [StringComparison]::OrdinalIgnoreCase) -and $full.EndsWith('.torrent') -and (Test-Path -LiteralPath $full)) { $o.tf = $full }
                    }
                    $sel = [string]$x.sel
                    if ($sel -match '^[0-9,\-]+$') { $o.sel = $sel }
                    if ($o.sel -and -not $o.tf) { continue }   # nunca baixar o pack inteiro por engano
                    $root = [string]$x.root
                    if ($root -and $root -notmatch '[\\/:*?"<>|]' -and $root -ne '..') { $o.root = $root }
                    $its += $o
                }
                $ok = $false
                if ($its.Count) { $ok = Start-Tarefa 'Baixar-Episodios -Itens $Itens' @{ Itens = $its } }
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
                Send $ctx (@{ m = (Get-Capas) } | ConvertTo-Json -Compress)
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
            '/api/ping'     { $seen = $true; $last = Get-Date; $script:ByeAt = $null; Send $ctx '{}' }
            '/api/bye'      { $script:ByeAt = Get-Date; Send $ctx '{}' }
            '/api/progress' {
                $arqProg = Join-Path $cacheDir 'onepace-progresso.json'
                if ($ctx.Request.HttpMethod -eq 'POST') {
                $origem = [string]$ctx.Request.Headers['Origin']
                if ($origem -and $origem -ne 'http://localhost:47321') { throw 'Origem nao permitida.' }
                    $raw = (New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)).ReadToEnd()
                    if ($raw.Length -gt 4000) { throw 'Progresso grande demais.' }
                    $o = $raw | ConvertFrom-Json
                    $pos = $null
                    if ($o.pos -and ($null -ne $o.pos.i) -and ($null -ne $o.pos.j) -and ($null -ne $o.pos.n)) { $pos = @{ i = [int]$o.pos.i; j = [int]$o.pos.j; n = [int]$o.pos.n } }
                    $dados = @{ pos = $pos; hide = [bool]$o.hide }
                    Set-Oculto $arqProg $false
                    ($dados | ConvertTo-Json -Compress) | Set-Content -LiteralPath $arqProg -Encoding UTF8
                    Set-Oculto $arqProg $true
                    Send $ctx (@{ ok = $true } | ConvertTo-Json -Compress)
                } else {
                    $txt = '{}'
                    if (Test-Path -LiteralPath $arqProg) { try { $txt = (Get-Content -LiteralPath $arqProg -Raw -Encoding UTF8); $null = $txt | ConvertFrom-Json } catch { $txt = '{}' } }
                    Send $ctx $txt
                }
            }
            '/api/excluir' {
                # Manda episodios para a Lixeira do Windows (nunca apaga de vez). So aceita arquivos .mkv achados na pasta do programa.
                $origem = [string]$ctx.Request.Headers['Origin']
                if ($origem -and $origem -ne 'http://localhost:47321') { throw 'Origem nao permitida.' }
                $b = Read-Body $ctx
                $ok = 0; $falhas = @()
                Add-Type -AssemblyName Microsoft.VisualBasic
                $todos = @(Get-Mkvs)
                foreach ($nome in @($b.names)) {
                    $nome = [string]$nome
                    $alvo = $todos | Where-Object { $_.Name -eq $nome } | Select-Object -First 1
                    if (-not $alvo) { $falhas += @{ n = $nome; erro = 'Arquivo nao encontrado.' }; continue }
                    try {
                        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($alvo.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
                        $ok++
                    } catch {
                        $falhas += @{ n = $nome; erro = $_.Exception.Message }
                        Log-Erro ('EXCLUIR | ' + $nome + ' | ' + $_.Exception.Message)
                    }
                }
                Send $ctx (@{ ok = $ok; falhas = @($falhas) } | ConvertTo-Json -Depth 4 -Compress)
            }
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
    } catch {
        $msgErro = $_.Exception.Message
        Log-Erro ('ERRO ' + $rota + ' | ' + $msgErro + ' | ' + $_.ScriptStackTrace)
        # Devolve o erro real para a janela (em vez de cortar a conexao e aparecer so "Failed to fetch")
        try {
            $bErro = [Text.Encoding]::UTF8.GetBytes((@{ erro = ('Falha em ' + $rota + ': ' + $msgErro) } | ConvertTo-Json -Compress))
            $ctx.Response.StatusCode = 500
            $ctx.Response.ContentType = 'application/json; charset=utf-8'
            $ctx.Response.ContentLength64 = $bErro.Length
            $ctx.Response.OutputStream.Write($bErro, 0, $bErro.Length)
            $ctx.Response.Close()
        } catch { try { $ctx.Response.Abort() } catch {} }
    }
    $last = Get-Date; $prevTick = Get-Date
    if ($sw.ElapsedMilliseconds -gt 1500 -and $rota -ne '/api/pick') { Log-Erro ('LENTO ' + $rota + ' ' + $sw.ElapsedMilliseconds + 'ms') }
}
$listener.Stop()
