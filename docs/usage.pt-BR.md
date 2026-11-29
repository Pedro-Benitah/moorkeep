# Guia de uso

## Linha de comando

```
moorkeep.cmd [--profile <nome> | --config-dir <pasta>] [<pasta> | --here]     abre o menu
moorkeep.cmd [--profile <nome>] doctor                                        confere a instalação
moorkeep.cmd version | help
moorkeep.ps1 [--profile <nome> | --config-dir <pasta>] exec <args do claude>  roda o claude (PowerShell)
```

Os dois arquivos ficam em `%LOCALAPPDATA%\Programs\Moorkeep`. O instalador não altera o `PATH`.

Tudo o que vem depois de `exec` vai para o `claude` na pasta atual, e o Moorkeep devolve o código
de saída dele. Use o `moorkeep.ps1`: o `moorkeep.cmd` recusa o `exec`, porque o `cmd.exe` relê os
argumentos de um arquivo de lote, que poderiam executar comandos ou chegar alterados.

- Dentro do PowerShell: `& "...\moorkeep.ps1" exec -p 'texto com & e %'`. Vale a interpretação do
  próprio PowerShell para o que você digita: use aspas; para passar um `--` literal, escreva `'--'`.
- A partir de outro programa: `powershell -NoProfile -ExecutionPolicy RemoteSigned -File "...\moorkeep.ps1" exec ...`.
  Os argumentos chegam exatamente como foram passados.

| Código | Significado |
| --- | --- |
| 0 | Saída normal |
| 64 | Opção do lançador desconhecida ou inconsistente |
| 69 | claude não encontrado ou não iniciou (`doctor`: alguma verificação falhou) |
| 70 | Erro inesperado do lançador |
| 72 | Instalação incompleta (informado pelo `.cmd`) |
| 78 | Configuração inválida ou perfil inexistente; nada foi executado |

## Pasta de trabalho

Ao iniciar, vale nesta ordem: a pasta passada na linha de comando; a pasta de onde o Moorkeep foi
chamado (`--here` força isso); e, quando essa pasta é a sua pasta pessoal, uma pasta do sistema, a
do próprio Moorkeep ou a de configuração do perfil, a última pasta usada.

Pressione `P` para trocar: número da lista de recentes, caminho digitado ou colado, ou pasta
arrastada para a janela. São guardadas até nove pastas por perfil em
`%LOCALAPPDATA%\Moorkeep\state.json`; apagar o arquivo não causa problema.

## Perfis

Sem configuração, o Moorkeep usa o ambiente com que foi iniciado, como se você rodasse o `claude`.
Para perfis separados, veja [configuration](configuration.md). Exemplo de instalação:

```powershell
powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.0\scripts\Install.ps1 `
  -ProfileName trabalho -ConfigDirectory '%USERPROFILE%\.claude-trabalho' -Language pt-BR `
  -DesktopShortcut -ShortcutName 'Claude (trabalho)'
```

O perfil vale só para os processos que o Moorkeep inicia. Ele nunca alterna perfis sozinho; use
cada conta dentro dos termos que se aplicam a ela.

## Atualizar, voltar e desinstalar

```powershell
$raiz = "$env:LOCALAPPDATA\Programs\Moorkeep"
$scripts = "$raiz\versions\$(Get-Content "$raiz\current.txt")\scripts"

# Atualizar a partir de uma release baixada (o hash é conferido antes de instalar)
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Update.ps1" -PackagePath .\moorkeep-X.Y.Z.zip -ChecksumPath .\SHA256SUMS.txt

# Voltar à versão anterior, ou devolver um atalho que o instalador substituiu
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Rollback.ps1"
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Rollback.ps1" -RestoreShortcuts

# Remover (-RemoveUserData apaga também as preferências; -WhatIf mostra a prévia)
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Uninstall.ps1"
```

Não existe atualização automática. A desinstalação não toca no Claude Code, nas pastas de
configuração dele, em credenciais nem em sessões.

## Problemas comuns

| Sintoma | O que fazer |
| --- | --- |
| "Não encontrei o executável claude" | Instale o Claude Code ou defina `claudePath` na configuração. |
| "Lista de sessões indisponível" | Rode `claude agents --json`; atualize o Claude Code se for antigo. |
| "a execução de scripts foi desabilitada" ao instalar | Use os comandos como estão; se persistir, verifique a Política de Grupo. |
| A janela mostra um erro e espera | Leia a mensagem e pressione uma tecla. O `doctor` confere a instalação. |
| O Claude Code pede confiança na pasta toda vez | Você está na pasta pessoal; pressione `P` e escolha um projeto. |
