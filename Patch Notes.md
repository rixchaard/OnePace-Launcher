# Patch notes: One Pace Launcher

Cada atualização do `OnePace-Launcher-Janela.ps1` entra aqui, da mais nova para a mais antiga.
As notas dos patches 1 a 6 foram escritas depois, a partir do histórico da conversa.

---

## Patch 10 (15/12/2026): Onigashima 30 volta e a lista fica em ordem
- **Onigashima 30 não é mais ocultado.** O corte do Patch 9 estava um episódio adiantado. Agora ficam ocultos só os episódios anteriores ao Onigashima 30 (que já estão no Wano). A regra usa o número do episódio no nome do arquivo ("Onigashima 30" em diante). Se o arquivo não tiver esse número, usa o capítulo no começo do nome: 1015 em diante. Os limites estão nas constantes `ONI_EP` (30) e `ONI_CAP` (1015).
- **Lista do pack em ordem crescente:** Onigashima 30, 31, ... 48 e depois End of Wano 01 a 04. Isso vale para qualquer pack: os que não são do Onigashima ficam em ordem pelo capítulo no começo do nome ou, sem ele, pelo número no nome.
- A seleção em intervalo (Shift+clique) segue a ordem que aparece na tela.

## Patch 9 (15/12/2026): Cards iguais, Onigashima sem repetir o Wano, QA geral
- **Cards do mesmo tamanho.** Todos os cards (sagas e arcos) têm a mesma proporção de capa e a mesma altura de título (2 linhas). A imagem preenche o card inteiro, alinhada pelo topo. Quando a capa tem outra proporção, uma pequena faixa de baixo pode ser cortada.
- **Onigashima não repete o Wano.** Na lista do pack "Onigashima Paced - Full Batch", episódios até o capítulo 1015 (o que já está no Wano 63, capítulos 1014-1015) ficam ocultos; aparecem só os do Onigashima 30 em diante (ajustado no Patch 10), até End of Wano 04. Aparece um aviso com quantos foram ocultados. O capítulo é lido do começo do nome do arquivo (ex.: `[1016] Onigashima 30 ...`). Arquivo sem número no início não é ocultado. O limite está na constante `ONI_DESDE` (1016).
- **Episódio 16 do Alabasta repetido.** O One Pace lançou esse episódio mais de uma vez ("Arabasta 16 is out! For real this time"), então existem torrents diferentes do mesmo episódio. A identificação ficou mais tolerante: só contam arco, número e Extended; o resto do título (versão, "fixed", "dual audio" etc.) é ignorado. Se ainda repetir, preciso do título exato dos dois.
- **Enies Lobby não mistura mais com Post-Enies Lobby.** A busca por "Enies Lobby" também trazia os episódios do Post-Enies Lobby. Agora cada episódio vai para o arco de nome mais específico, e o card de um arco só mostra os episódios dele.
- **QA geral** (teste automático com 185 verificações): todas as 11 sagas e todos os arcos, em Melhor qualidade, 1080p e 480p, mais a saga inteira. Verificado: sem episódios duplicados, ordem crescente, nenhum arco vazio, sem 480p vazando no 1080p, sem pack repetindo episódios. Resultado: 0 problemas. Os dados do teste são simulados com os padrões de nome do Nyaa; não substitui conferir com o Nyaa de verdade.

## Patch 8 (15/12/2026): Lista em ordem crescente
- Na saga inteira, os arcos aparecem na ordem do site: Reverse Mountain, Whisky Peak, Koby-Meppo, Little Garden, Drum Island, Alabasta. Antes, o Koby-Meppo vinha primeiro, porque o torrent dele começa no capítulo 83.
- Dentro de cada arco, os episódios seguem o número (01, 02, ... 10, 21), com a versão Extended logo depois da normal. Packs ficam no começo do arco.
- Busca digitada à mão (fora de uma saga) é ordenada pelo capítulo, como antes.

## Patch 7 (15/12/2026): Arabasta e Alabasta contam como o mesmo episódio
- Episódios que existem com o nome antigo "Arabasta" e o novo "Alabasta" (mesmos capítulos, checksum diferente) aparecem uma vez só.
- O episódio é identificado por arco, número e Extended. Capítulos, resolução e checksum são ignorados.
- Quando há mais de um torrent do mesmo episódio, vale a maior resolução. Empatou, vale o mais novo no Nyaa. Isso é uma suposição: se o antigo for o melhor, use "Todas".
- Isso vale ao escolher 1080p, 720p ou 480p, e não só em "Melhor qualidade". "Todas" continua mostrando tudo.

## Patch 6 (14/12/2026): Filtro de qualidade vale para packs e some com repetidos
- O filtro de qualidade agora também esconde packs de outra resolução (ex.: pack 480p com 1080p escolhido).
- Pack não aparece se o arco já tem episódios soltos na lista, para não baixar o mesmo episódio duas vezes.
- Packs sem resolução no título (ex.: Onigashima) e packs de arcos sem episódios soltos continuam aparecendo.

## Patch 5 (14/12/2026): Saga inteira = soma dos cards
- A saga inteira busca cada arco separadamente, igual ao card do arco, e junta tudo (progresso "Buscando 3/9...").
- O card do arco 12 (Alabasta) busca "Arabasta" e "Alabasta" por duas vias (só episódios e episódios mais packs) e junta o resultado. Agora mostra os 21 episódios.

## Patch 4 (14/12/2026): Seletor de qualidade
- Novo seletor ao lado de "Extended": Melhor qualidade (padrão), 1080p, 720p, 480p, Todas.
- "Melhor qualidade" deixa um torrent por episódio, o de maior resolução.
- Ao mudar o filtro, os episódios novos visíveis são marcados de novo.

## Patch 3 (14/12/2026): Busca no Nyaa lê várias páginas
- O RSS do Nyaa devolve no máximo 75 itens por página. Agora o launcher lê até 4 páginas enquanto a página vier cheia.

## Patch 2 (14/12/2026): Busca mais tolerante e diagnóstico
- O nome do arco é comparado ignorando maiúsculas, hífen e espaços.
- Se nada é achado, tenta só o nome do arco e depois a palavra mais longa dele.
- A tela "Nada encontrado" mostra as buscas feitas (quantos resultados no Nyaa, quantos aceitos) e um botão para abrir a busca no Nyaa. As mesmas linhas vão para o `onepace-log.txt`.

## Patch 1 (14/12/2026): Arcos alinhados ao site e packs de arco
- Water Seven: a busca usava "Water 7"; agora usa "Water Seven" (e também "Water 7").
- Torrents de arco inteiro (ex.: `[One Pace][525-548] Impel Down [720p]`) são tratados como pack, com lista de episódios e caixinhas. Episódios soltos continuam como antes.
- Torrents "(Defunct)" são ignorados. Entre cópias do mesmo torrent, vale a com mais seeders.
- Novos arcos do site: 9.5 Koby-Meppo, 22.5 Adventures of the Straw Hats, 30.5 Wapol's Omnivorous Hurrah. Whisky Peak também busca "Whiskey Peak".
- Capas corrigidas: Alabasta e Fishman Island apontavam para um nome de imagem que não existe no site.

## Patch 0 (14/12/2026): Seleção de episódios do pack do Onigashima
- A lista de episódios do pack aparece sozinha, com caixinhas, tamanho e "Novo" ou "Já tem". Só os episódios que você ainda não tem vêm marcados. Shift+clique marca um intervalo.
- Baixa só os arquivos escolhidos e move os `.mkv` para a pasta de vídeos.
- Colar link do Nyaa ou `magnet:` lista o pack. Código morto removido.
