# One Pace Launcher - TestChoose: preview arquivos do torrent + seleção
# Teste isolado para validar a lógica antes de aplicar no principal

if ($PSScriptRoot) { $base = $PSScriptRoot }
else { $base = Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
Set-Location -LiteralPath $base

$mkvDirPadrao = 'C:\Program Files\MKVToolNix'

function Find-Tool {
    param([string]$Nome)
    $p = Join-Path $mkvDirPadrao $Nome
    if (Test-Path -LiteralPath $p) { return $p }
    $c = Get-Command $Nome -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return $null
}

function Get-TorrentFiles([string]$MagnetOuUrl) {
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { throw "aria2 não encontrado" }

    # Baixa metadados (sem baixar o conteúdo)
    $tmpTorrent = Join-Path $env:TEMP "onepace_torrent_$([guid]::NewGuid()).torrent"

    if ($MagnetOuUrl -like 'magnet:*') {
        # Magnet: baixa metadata e salva como .torrent
        & $aria --bt-metadata-only=true --bt-save-metadata=true --dir=$env:TEMP --out="$(Split-Path $tmpTorrent -Leaf)" $MagnetOuUrl 2>&1 | Out-Null
    } else {
        # URL .torrent: baixa o arquivo
        & $aria --dir=$env:TEMP --out="$(Split-Path $tmpTorrent -Leaf)" $MagnetOuUrl 2>&1 | Out-Null
    }

    if (-not (Test-Path -LiteralPath $tmpTorrent)) {
        throw "Falha ao obter arquivo .torrent"
    }

    # Lista arquivos do torrent
    $saida = & $aria -S $tmpTorrent 2>&1
    Remove-Item -LiteralPath $tmpTorrent -Force -ErrorAction SilentlyContinue

    # Parse da saída do aria2c -S
    # Exemplo:
    # idx|path/length
    # ===
    # 1|Video/1000.mkv|1.2GiB
    # 2|Video/1001.mkv|1.1GiB
    $arquivos = @()
    $parsing = $false
    foreach ($linha in $saida -split "`n") {
        $linha = $linha.Trim()
        if ($linha -eq '===') { $parsing = $true; continue }
        if (-not $parsing) { continue }
        if (-not $linha) { continue }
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

function Baixar-ComSelecao([string]$MagnetOuUrl, [int[]]$Indices) {
    $aria = Find-Tool 'aria2c.exe'
    if (-not $aria) { throw "aria2 não encontrado" }

    $selectArg = ($Indices | Sort-Object | ForEach-Object { "$_" }) -join ','
    $pastaVideos = Join-Path $base 'Episodios'
    New-Item -ItemType Directory -Force $pastaVideos | Out-Null

    Write-Host "Baixando arquivos: $selectArg"
    & $aria "--dir=$pastaVideos" --seed-time=0 --follow-torrent=mem --file-allocation=none --allow-overwrite=true --auto-file-renaming=false --select-file=$selectArg --summary-interval=2 --console-log-level=warn $MagnetOuUrl
    return $LASTEXITCODE -eq 0
}

# ===== TESTE MANUAL =====
Write-Host "=== TESTE: Listar arquivos de um magnet/torrent ===" -ForegroundColor Cyan
Write-Host "Cole o magnet link ou URL .torrent do Onigashima (ou Enter para pular):" -ForegroundColor Yellow
$inputMagnet = Read-Host

if ($inputMagnet) {
    try {
        Write-Host "Obtendo lista de arquivos..." -ForegroundColor Cyan
        $files = Get-TorrentFiles $inputMagnet
        if ($files.Count -eq 0) {
            Write-Host "Nenhum arquivo encontrado no torrent" -ForegroundColor Red
        } else {
            Write-Host ("Encontrados {0} arquivos:" -f $files.Count) -ForegroundColor Green
            $files | Format-Table Index, Name, Size -AutoSize

            Write-Host "`nDigite os índices para baixar (ex: 1,3,5 ou 1-5), ou Enter para cancelar:" -ForegroundColor Yellow
            $sel = Read-Host
            if ($sel) {
                $indices = @()
                foreach ($p in $sel -split ',') {
                    $p = $p.Trim()
                    if ($p -match '^(\d+)-(\d+)$') {
                        $indices += @([int]$matches[1]..[int]$matches[2])
                    } elseif ($p -match '^\d+$') {
                        $indices += [int]$p
                    }
                }
                $indices = $indices | Sort-Object -Unique
                if ($indices.Count -gt 0) {
                    Write-Host "Iniciando download de $($indices.Count) arquivo(s)..." -ForegroundColor Cyan
                    $ok = Baixar-ComSelecao $inputMagnet $indices
                    if ($ok) { Write-Host "Download concluído!" -ForegroundColor Green }
                    else { Write-Host "Falha no download" -ForegroundColor Red }
                }
            }
        }
    } catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
}

Write-Host "`nPressione Enter para sair..."
Read-Host | Out-Null