# One Pace Launcher

**Assista One Pace em PT-BR sem complicação.**

O One Pace Launcher é um aplicativo para Windows que facilita a busca, o download e a preparação dos episódios do projeto [One Pace](https://onepace.net/), com suporte a legendas em português brasileiro.

Pesquise episódios, baixe torrents, importe legendas `.ass` e prepare seus vídeos para assistir em poucos passos.

---

## Funcionalidades

- **Busca de episódios:** pesquisa episódios e packs do One Pace no Nyaa.
- **Download integrado:** utiliza aria2 para baixar torrents e magnet links.
- **Seleção de arquivos:** permite escolher episódios específicos de um torrent quando disponível.
- **Legendas PT-BR:** importa arquivos `.ass` ou `.zip` e incorpora as legendas aos vídeos.
- **Fontes:** extrai automaticamente as fontes incorporadas nos episódios.
- **Organização:** identifica episódios baixados e apresenta o status das legendas.
- **Reprodução:** abre a pasta de episódios diretamente no VLC.
- **Instalação de requisitos:** instala FFmpeg, MKVToolNix e aria2 pelo Winget.

## Download

Acesse a página de Releases para baixar a versão mais recente:

**[Baixar One Pace Launcher](https://github.com/rixchaard/OnePace-Launcher/releases/latest)**

Baixe o arquivo `OnePace-Launcher.exe` e execute-o no Windows.

> O Windows poderá solicitar confirmação de administrador na primeira execução.

## Como usar

### 1. Prepare sua pasta

Coloque o executável em uma pasta onde deseja armazenar seus episódios.

Exemplo:

```text
One Pace/
├── OnePace-Launcher.exe
├── Episodios/
├── Legendas/
└── Fontes/
```

A pasta `Episodios` é opcional. Se existir, os vídeos serão armazenados nela. Caso contrário, o launcher utiliza a própria pasta do programa.

### 2. Instale os requisitos

Abra o launcher e acesse a aba **Início**.

Utilize a opção **Instalar requisitos** para instalar:

- FFmpeg
- MKVToolNix
- aria2

É necessário ter o Winget disponível no Windows.

Depois da instalação, feche e abra novamente o launcher.

O VLC Player também precisa estar instalado para utilizar a função de reprodução.

### 3. Baixe os episódios

1. Acesse a aba **Baixar**.
2. Escolha a saga ou o arco desejado.
3. Pesquise os episódios disponíveis.
4. Selecione os episódios que deseja baixar.
5. Clique em **Baixar**.

Os downloads serão direcionados à pasta de episódios configurada.

### 4. Importe as legendas PT-BR

As legendas podem ser obtidas no projeto de legendas One Pace PT-BR:

**[Acessar One Pace PT-BR](https://onepaceptbr.github.io/)**

Baixe os arquivos de legenda correspondentes aos episódios e utilize o botão **Importar** na aba Baixar.

O launcher aceita arquivos `.ass` e `.zip`.

As legendas devem ficar organizadas dentro da pasta `Legendas`, mantendo os nomes compatíveis com os episódios.

### 5. Prepare os episódios

Na aba **Início**, utilize **Episódios novos**.

O launcher verifica os vídeos, atualiza as fontes disponíveis e incorpora as legendas PT-BR correspondentes aos arquivos `.mkv`.

Também é possível executar essas tarefas separadamente:

- **Juntar legendas:** processa novamente os episódios que possuem legendas correspondentes.
- **Atualizar fontes:** extrai as fontes incorporadas nos vídeos e organiza os arquivos na pasta `Fontes`.

### 6. Assista

Na aba **Início**, clique em **Assistir** para abrir a pasta de episódios no VLC Player.

Pronto! Seus episódios estarão preparados para reprodução.

---

## Estrutura de arquivos

A estrutura recomendada é:

```text
One Pace/
├── OnePace-Launcher.exe
├── Episodios/
│   ├── Episodio 01.mkv
│   └── Episodio 02.mkv
├── Legendas/
│   └── Arco correspondente/
│       ├── Episodio 01.ass
│       └── Episodio 02.ass
└── Fontes/
    ├── Fonte 01.ttf
    └── Fonte 02.otf
```

- `Episodios`: armazena os vídeos baixados.
- `Legendas`: armazena os arquivos `.ass` utilizados na incorporação.
- `Fontes`: armazena fontes extraídas dos episódios.

A pasta `Fontes` pode ser criada e preenchida pelo próprio launcher.

## Requisitos

| Componente | Finalidade |
|---|---|
| Windows | Sistema operacional |
| Microsoft Edge | Interface do launcher, quando disponível |
| Winget | Instalação dos requisitos |
| FFmpeg | Análise dos vídeos por meio do `ffprobe` |
| MKVToolNix | Incorporação de legendas e fontes |
| aria2 | Download dos episódios |
| VLC Player | Reprodução dos vídeos |

## Solução de problemas

**O launcher não encontra o FFmpeg ou o MKVToolNix**

Utilize a opção **Instalar requisitos** na aba Início. Depois, feche e abra novamente o programa.

**O launcher não encontra as legendas**

Verifique se a pasta `Legendas` está ao lado do executável e se os arquivos `.ass` correspondem aos nomes dos episódios.

**O botão Assistir não funciona**

Verifique se o VLC Player está instalado no Windows.

**O download não começa**

Verifique sua conexão e se o aria2 foi instalado corretamente.

---

## Créditos

Este projeto utiliza e reconhece o trabalho de:

- [One Pace Project](https://onepace.net/) — projeto de edição do anime One Piece.
- [One Pace PT-BR](https://onepaceptbr.github.io/) — projeto de legendas em português brasileiro.
- [Nyaa](https://nyaa.si/) — catálogo de torrents.
- [aria2](https://github.com/aria2/aria2) — ferramenta de download.
- [MKVToolNix](https://mkvtoolnix.download/) — manipulação de arquivos MKV.
- [FFmpeg](https://ffmpeg.org/) — ferramentas de análise e processamento de mídia.

## Sobre o projeto

O One Pace Launcher é um projeto independente, desenvolvido para facilitar o acesso aos episódios do One Pace com legendas PT-BR.

Não é um produto oficial do One Pace Project nem possui afiliação oficial com seus responsáveis.

**One Pace Launcher — menos configuração, mais One Piece.**
