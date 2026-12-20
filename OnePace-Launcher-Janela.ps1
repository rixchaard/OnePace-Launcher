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
</style></head><body><div class="wrap">
<aside><div class="logo">ONE PACE</div><div class="tag">LEGENDAS PT-BR</div><nav>
<button data-p="home" class="on" onclick="go('home')"><svg viewBox="0 0 24 24"><path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V21h14V9.5"/><path d="M10 21v-6h4v6"/></svg>Início</button><button data-p="eps" onclick="go('eps')"><svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="2"/><path d="M7 3v18M17 3v18M3 8h4M3 12h4M3 16h4M17 8h4M17 12h4M17 16h4"/></svg>Episódios</button><button data-p="dl" onclick="go('dl')"><svg viewBox="0 0 24 24"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M4 21h16"/></svg>Baixar</button><button data-p="con" onclick="go('con')"><svg viewBox="0 0 24 24"><path d="m4 7 5 5-5 5"/><path d="M12 18h8"/></svg>Console</button></nav></aside>
<main><div class="pages">
<div class="page on" id="home"><h1>Início</h1><div class="sub">Baixe episódios e junte as legendas num lugar só.</div>
<div class="reqbox" id="reqbox" style="display:none"><div><b>Antes de começar: instale os requisitos</b><p id="reqtxt">FFmpeg, MKVToolNix e aria2 são necessários para o launcher funcionar.</p></div><button class="b act" onclick="run('req')">Instalar requisitos</button></div>
<div class="reqok" id="reqok" style="display:none">✓ Requisitos instalados</div>
<div class="stats"><div class="stat"><small>EPISÓDIOS</small><b id="s1">–</b></div><div class="stat"><small>COM PT-BR</small><b id="s2">–</b></div><div class="stat"><small>FALTA JUNTAR</small><b id="s3">–</b></div><div class="stat"><small>FONTES</small><b id="s4">–</b></div></div>
<div class="note"><span><b>As legendas não são automáticas.</b> Baixe os .ass (ou o .zip) no site e coloque na pasta <b>Legendas</b>, ao lado do programa.</span><a class="gb" href="https://onepaceptbr.github.io/" target="_blank">Site das legendas</a><button class="gb act" onclick="impLeg()">Importar</button></div>
<details class="ferr"><summary>Ferramentas</summary>
<div class="row"><div>Episódios novos<p>Atualiza as fontes e junta as legendas de todos os episódios.</p></div><button class="b act" onclick="run('tudo')">Executar</button></div>
<div class="row"><div>Juntar legendas<p>Refaz todos os episódios que têm .ass.</p></div><button class="b act" onclick="run('juntar')">Juntar</button></div>
<div class="row"><div>Escolher episódios<p>Abre a janela do Windows para escolher os arquivos.</p></div><button class="b act" onclick="abrir()">Escolher...</button></div>
<div class="row"><div>Atualizar fontes<p>Copia para a pasta Fontes as fontes dos vídeos novos.</p></div><button class="b act" onclick="run('fontes')">Atualizar</button></div></details></div>
<div class="page" id="eps"><h1>Episódios</h1><div class="sub">Seus episódios por saga e arco, com o status da legenda.</div>
<div id="ecards"><div class="cards" id="ecgrid"><span class="dim">Carregando...</span></div></div>
<div id="esaga" style="display:none"><div class="atool"><button class="b g" onclick="eView('sagas')">← Sagas</button><h2 id="estit"></h2><button class="gb" onclick="eSagaTodos()" title="Ver todos os episódios desta saga">Saga inteira</button></div><div class="cards" id="eagrid"></div></div>
<div id="earc" style="display:none"><div class="atool"><button class="b g" onclick="eVoltar()">← Voltar</button><h2 id="eatit"></h2></div><div class="filt"><div class="chips" id="fchips"></div><input id="eq" style="margin-left:auto" placeholder="Buscar episódio..." oninput="drawList()"></div><div id="list"></div></div></div>
<div class="page" id="dl"><div class="head"><div><h1>Baixar</h1><div class="sub">Busca os episódios no Nyaa e baixa direto para a pasta dos vídeos.</div></div><div class="hbtn"><a class="gb" href="https://onepaceptbr.github.io/" target="_blank" title="Abrir o site das legendas PT-BR"><svg viewBox="0 0 24 24"><path d="M14 4h6v6"/><path d="M20 4 10 14"/><path d="M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>Legendas</a><button class="gb act" onclick="impLeg()" title="Importar legendas (.zip ou .ass)"><svg viewBox="0 0 24 24"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M12 12v6M9 15h6"/></svg>Importar</button></div></div>
<div id="dcards"><div class="tools2"><input id="bq" style="flex:1;width:auto" placeholder="Buscar por nome, ou colar link do Nyaa / magnet..." onkeydown="if(event.key=='Enter')buscarTxt()"><button class="b g" onclick="buscarTxt()">Buscar</button></div><div class="cards" id="cgrid"></div></div>
<div id="dsaga" style="display:none"><div class="atool"><button class="b g" onclick="viewSet('sagas')">← Sagas</button><h2 id="stit"></h2><button class="gb" onclick="sagaTodas()" title="Buscar todos os arcos desta saga de uma vez">Saga inteira</button></div><div class="cards" id="agrid"></div></div>
<div id="darc" style="display:none"><div class="atool"><button class="b g" onclick="voltar()">← Voltar</button><h2 id="atit"></h2><span class="dim" id="bsel"></span><label class="chkl"><input type="checkbox" id="bext" checked onchange="filtra();bmarcar()"> Extended</label><select id="bqual" onchange="filtra();bmarcar()" title="Qualidade do vídeo"><option value="best">Melhor qualidade</option><option value="1080">1080p</option><option value="720">720p</option><option value="480">480p</option><option value="all">Todas</option></select><button class="gb" id="bpk" style="display:none" onclick="packsTodos()" title="Recolher ou expandir a lista de episódios de todos os packs">Recolher packs</button><div class="seg" title="Shift+clique marca um intervalo"><button onclick="marcar('novo')">Novos</button><button onclick="marcar('all')">Todos</button><button onclick="marcar('none')">Limpar</button></div></div><div id="bres"></div></div>
</div>
<div class="page" id="con"><h1>Console</h1><div class="sub">Saída das tarefas.</div><pre id="log"></pre></div></div></main></div>
<div class="bar"><span class="dot" id="dot"></span><span id="st">Pronto</span><span class="dim" id="st2"></span><span id="er" style="color:#f87171;font-size:12px"></span><div class="prog"><i id="pg"></i></div><button class="b g" id="stop" style="display:none" onclick="api('/api/stop')">Parar</button><button class="play" id="play">▶ ASSISTIR</button></div>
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
</script></body></html>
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

$last = Get-Date; $seen = $false
:main while ($true) {
    $t = $listener.GetContextAsync()
    while (-not $t.AsyncWaitHandle.WaitOne(1000)) {
        if ($seen -and ((Get-Date) - $last).TotalSeconds -gt 12) { break main }
    }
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
