# One Pace Launcher

Launcher desktop para **One Pace** (versão PT-BR) — baixa episódios via Nyaa, junta legendas e abre no VLC.

## Funcionalidades

- **Busca no Nyaa** via RSS (episódios individuais + packs como Onigashima)
- **Download** com aria2c (suporta `.torrent` e magnet links)
- **Juntar legendas PT-BR** nos MKVs com mkvmerge (embute fontes)
- **Atualizar fontes** extraídas dos próprios vídeos
- **Interface visual** no Microsoft Edge (modo `--app`)
- **Status por episódio**: OK (PT-BR embutida) | Falta juntar | Sem .ass

## Requisitos

Instale via winget (opção 5 do menu "Instalar requisitos"):
- FFmpeg (`ffprobe`)
- MKVToolNix (`mkvmerge`, `mkvextract`)
- aria2 (`aria2c`)
- VLC Player

## Como usar

1. Coloque o `.exe` (ou `.ps1`) na pasta dos episódios One Pace
2. Pastas `Legendas/` e `Fontes/` devem estar ao lado
3. Execute → abre janela no Edge
4. **Baixar** → escolha saga/arco → marque episódios → **BAIXAR**
5. **Início** → **Episódios novos** (ou "Juntar legendas") → embute PT-BR + fontes
6. **▶ ASSISTIR** → abre VLC na pasta

## Estrutura esperada

```
OnePace-Launcher.exe
Episodios/           # seus .mkv aqui (ou na raiz)
Legendas/
  Arco 32 - Wano/
    Onigashima Paced/
      [1000] Onigashima 20 - Straw Hat Luffy.ass
      ...
Fontes/              # fontes .ttf/.otf extraídas
Capas/               # (opcional) capas .png dos arcos
icone.ico            # ícone do app
```

## Onigashima (pack completo)

O arco Onigashima no Nyaa é **um único torrent "Full Batch"**. O launcher:
- Encontra o pack via busca multi-termo (`Onigashima`, `Onigashima Paced`, etc.)
- **Futuro**: preview dos arquivos do torrent + seleção individual (`--select-file`)

## Compilar .exe

```powershell
ps2exe -inputFile "OnePace-Launcher-Janela-teste.ps1" -outputFile "OnePace-Launcher.exe" -noConsole -title "One Pace Launcher" -description "Launcher One Pace com legendas PT-BR" -version 1.0.0 -icon "icone.ico" -requireAdmin
```

## Scripts

| Arquivo | Descrição |
|---------|-----------|
| `OnePace-Launcher-Janela.ps1` | Original (referência) |
| `OnePace-Launcher-Janela-teste.ps1` | **Principal** (com fix Onigashima) |
| `OnePace-Launcher-TestChoose.ps1` | Teste isolado: preview torrent + seleção |

## Créditos

- Legendas PT-BR: [onepaceptbr.github.io](https://onepaceptbr.github.io/)
- Torrents: Nyaa.si
- One Pace Project