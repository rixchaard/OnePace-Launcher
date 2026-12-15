# GUIA.md — Manutenção do GitHub Actions e publicação do One Pace Launcher

Este documento orienta agentes de IA que trabalham no repositório `rixchaard/OnePace-Launcher`, especialmente na manutenção do workflow que compila o PowerShell em `.exe` e publica uma GitHub Release.

## 1. Contexto do projeto

- Repositório: https://github.com/rixchaard/OnePace-Launcher
- Branch principal: `master`
- Workflow: `.github/workflows/build.yml`
- Script principal: `OnePace-Launcher-Janela.ps1`
- Ícone usado na compilação: `icone.ico`
- Executável gerado: `OnePace-Launcher.exe`
- Compilador: módulo PowerShell `ps2exe`
- Publicação: `softprops/action-gh-release@v2`

O usuário prefere receber sempre o arquivo YAML completo, pronto para substituir o arquivo atual. **Nunca instrua o usuário a editar apenas uma etapa, linha ou trecho do YAML.** Se uma alteração no workflow for necessária, forneça o conteúdo integral de `build.yml`.

## 2. Workflow funcional atual

O workflow publicado em `master` usa dois jobs:

1. `build`, em `windows-latest`: faz checkout, instala PS2EXE, compila o `.ps1`, verifica se o `.exe` foi criado e publica o executável como artifact.
2. `release`, em `ubuntu-latest`: baixa o artifact e cria a GitHub Release com `OnePace-Launcher.exe`.

Ele pode ser executado:
- automaticamente quando uma tag `v*` é enviada;
- manualmente pela aba Actions, usando `workflow_dispatch` e informando uma versão, por exemplo `v1.0.1`.

O workflow utiliza `permissions: contents: write`, necessário para criar a Release.

**Antes de modificar qualquer coisa:** leia a versão atual diretamente do repositório. Não presuma que este documento contém a versão mais recente. Preserve os gatilhos, permissões, nomes dos jobs, nomes dos artifacts e etapas que já funcionam, salvo quando houver motivo técnico claro para alterá-los.

## 3. Histórico dos erros que já aconteceram

### Erro A — YAML inválido: `A sequence was not expected`

Mensagem vista no GitHub Actions:

`Invalid workflow file (Line: 2, Col: 7): A sequence was not expected`

Causa: o usuário substituiu o arquivo inteiro pelo conteúdo de uma etapa (`- name: Build .exe`). Uma etapa isolada começa com uma sequência YAML, mas não é um workflow completo. Etapas precisam estar dentro de `jobs.<job>.steps`.

Como evitar:
- Um workflow completo começa com propriedades de nível superior, como `name`, `on`, `permissions` e `jobs`.
- Não entregue somente um bloco `steps` quando o usuário precisa substituir `build.yml`.
- Confira a indentação e a hierarquia de `jobs`, `build`, `steps` e cada `- name`.

### Erro B — PS2EXE não criava o executável

O log chegava à etapa `Build .exe`, normalizava a versão `v1.0.1` para `1.0.1`, executava a tentativa de compilação e terminava com:

`Executable was not created!`

Não aparecia saída útil do PS2EXE entre a chamada e a verificação do arquivo.

A causa identificada foi a forma de chamar o PS2EXE. O arquivo `ps2exe.ps1` do projeto do módulo define a função `Invoke-ps2exe`; executar o script diretamente não garante que a função seja invocada. A correção foi importar o módulo e chamar explicitamente a função:

```powershell
Import-Module ps2exe -Force -ErrorAction Stop
$command = Get-Command Invoke-ps2exe -ErrorAction Stop
Invoke-ps2exe `
  -inputFile "OnePace-Launcher-Janela.ps1" `
  -outputFile "OnePace-Launcher.exe" `
  -noConsole `
  -title "One Pace Launcher" `
  -description "Launcher One Pace com legendas PT-BR" `
  -version $exeVersion `
  -iconFile "icone.ico" `
  -requireAdmin
```

Depois, o workflow verifica `Test-Path "OnePace-Launcher.exe"` e falha explicitamente se o arquivo não existir.

### Erro C — argumentos e parâmetros do PS2EXE

Cuidados que já foram identificados:
- `-version` deve receber uma versão numérica, como `1.0.1`, e não `v1.0.1`.
- O workflow remove o prefixo `v` (e também tolera `v.`) antes de passar a versão ao PS2EXE.
- O parâmetro correto para o ícone do PS2EXE é `-iconFile`, não `-icon`.
- Em PowerShell, não use `ls -la` como se fosse um comando Unix. Para listar arquivos, use `Get-ChildItem`.
- A versão do PS2EXE usada deve ser compatível com a sintaxe do script. O PS2EXE tradicional tem limitações de compatibilidade com recursos de PowerShell; se a compilação acusar erro de sintaxe, investigue a mensagem e o script antes de trocar de compilador.

## 4. Regras para alterar o workflow

1. **Leia o workflow atual no GitHub antes de editar.**
2. Faça uma alteração por vez e preserve o que está funcionando.
3. Sempre entregue o arquivo `build.yml` inteiro, nunca um fragmento para substituição parcial.
4. Não renomeie `OnePace-Launcher-Janela.ps1`, `icone.ico` ou `OnePace-Launcher.exe` sem atualizar todas as referências.
5. Não remova a verificação da existência do `.ps1`, do ícone ou do `.exe` sem uma justificativa.
6. Não remova `actions/upload-artifact` ou `actions/download-artifact` sem redesenhar corretamente a transferência do arquivo entre os jobs.
7. O job `release` depende do job `build` (`needs: build`).
8. O job que cria Release precisa de `contents: write`.
9. Mantenha `if-no-files-found: error` para detectar falha de compilação em vez de publicar uma Release vazia.
10. Não crie uma tag e não publique uma Release sem autorização explícita do usuário.
11. Não invente sucesso: aguarde o resultado real do GitHub Actions.
12. Se o workflow falhar, peça ou consulte o log completo da etapa que falhou e corrija com base na mensagem concreta.

## 5. Como publicar uma versão

### Execução manual

1. Abrir o repositório no GitHub.
2. Ir para **Actions**.
3. Selecionar **Build & Release**.
4. Clicar em **Run workflow**.
5. Selecionar a branch `master`.
6. Informar uma versão, por exemplo `v1.0.2`.
7. Executar e acompanhar os jobs `Build .exe` e `Publish GitHub Release`.

### Execução por tag

O workflow também aceita tags com prefixo `v`, por exemplo `v1.0.2`. O job de build compila e o job de release publica a versão correspondente.

Não publique a mesma tag novamente sem verificar se ela já existe. Para corrigir uma Release existente, verifique primeiro a tag e a estratégia adequada; não sobrescreva ou force alterações sem autorização.

## 6. Diagnóstico de falhas

Ao analisar uma falha, siga esta ordem:

1. Identifique se o erro ocorreu ao validar o YAML, no checkout, na instalação do PS2EXE, na compilação, no upload do artifact, no download do artifact ou na criação da Release.
2. Leia a primeira mensagem de erro real, não apenas a última linha que encerrou o job.
3. Confirme se o arquivo `OnePace-Launcher-Janela.ps1` existe na raiz do repositório.
4. Confirme se `icone.ico` existe na raiz, pois o workflow atual o exige.
5. Confirme se `Import-Module ps2exe` e `Get-Command Invoke-ps2exe` funcionam.
6. Confira a versão numérica enviada ao parâmetro `-version`.
7. Confira se `OnePace-Launcher.exe` foi realmente criado e se tem tamanho maior que zero.
8. Só então investigue upload/download do artifact e permissões da Release.

Não esconda erros com `-ErrorAction SilentlyContinue` em etapas críticas. Use `$ErrorActionPreference = 'Stop'` e mensagens explícitas.

## 7. Arquivos do projeto e dependências

Na versão pública consultada, a raiz do repositório contém:
- `.github/workflows`
- `Fontes`
- `Legendas`
- `.gitignore`
- `OnePace-Launcher-Janela.ps1`
- `Patch Notes.md`
- `README.md`
- `icone.ico`

O script principal atualmente referencia `Legendas`, `Fontes`, `icone.ico` e ferramentas externas. Portanto, não remova pastas ou arquivos só porque parecem ser conteúdo auxiliar. Antes de retirar `Fontes` ou `Legendas` do repositório, implemente e teste uma alternativa real para obtenção automática desses recursos.

O objetivo futuro do produto é uma experiência simples:
1. usuário baixa o executável;
2. escolhe episódios no launcher;
3. launcher baixa os episódios;
4. launcher localiza e baixa a legenda PT-BR correta;
5. legenda e fontes são incorporadas ao MKV;
6. usuário assiste sem configuração manual desnecessária.

O catálogo de legendas informado pelo usuário é https://onepaceptbr.github.io/. As pastas do Google Drive seguem nomes de arco, por exemplo `Arco 26 - Ilha dos Homens-Peixe`, e contêm arquivos `.ass` com padrão de nome como `Fishman Island 01.ass`, `Fishman Island 02.ass` etc. Essa integração ainda precisa ser investigada e implementada; não afirme que o launcher já baixa as legendas automaticamente.

## 8. README e documentação

O README publicado está desatualizado em alguns pontos: ainda descreve um script de teste como principal e traz um comando de compilação antigo com `-icon` e outro nome de arquivo. Ao reconstruí-lo:
- use o script principal e o workflow atuais como fonte da verdade;
- não documente comandos de compilação obsoletos;
- explique claramente requisitos e instalação;
- diferencie o que já funciona do que é planejado;
- não prometa download automático de legendas até que esteja implementado e testado.

## 9. Comunicação com o usuário

O usuário prefere:
- instruções em português brasileiro;
- explicações diretas, passo a passo;
- receber o YAML completo sempre que houver alteração;
- não receber instruções como “troque somente esta linha” ou “substitua apenas esta etapa”;
- evitar mudanças desnecessárias em partes que já funcionam.

Ao propor uma alteração, explique o que será mudado e por quê. Não faça refatorações grandes junto com uma correção pequena do workflow.

---

**Regra principal:** o workflow atual já conseguiu compilar e publicar o executável. Trate-o como funcional e estável. Preserve-o; só altere quando houver necessidade concreta, teste a alteração e entregue sempre o arquivo YAML completo.
