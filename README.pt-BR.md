# Moorkeep

Um console persistente no Windows para sessões do [Claude Code](https://code.claude.com/docs/en/overview):
mande a sessão para segundo plano e a janela continua aberta, com o Agent View a um passo.

[![CI](https://github.com/Pedro-Benitah/moorkeep/actions/workflows/ci.yml/badge.svg)](https://github.com/Pedro-Benitah/moorkeep/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Pedro-Benitah/moorkeep)](https://github.com/Pedro-Benitah/moorkeep/releases)
[![Licença: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[English](README.md) · **Português (Brasil)**

> O Moorkeep é um projeto independente e não oficial. Não é feito, endossado nem mantido pela
> Anthropic. "Claude" e "Claude Code" são marcas da Anthropic e aparecem aqui só para dizer com o
> que o Moorkeep funciona. Você precisa da sua própria instalação do Claude Code e da sua conta.

![Demonstração: depois do /bg a janela volta ao menu e abre o Agent View](assets/demo.svg)

<sub>Gerada de uma execução real do lançador em um pseudoconsole, com um `claude` simulado e dados
sintéticos ([gerador](tests/E2E/render_demo.py)).</sub>

## O problema

Quando o Claude Code é aberto por um atalho da área de trabalho e você digita `/bg`, o CLI manda a
sessão para segundo plano e **encerra de propósito** para liberar o terminal. Um atalho não tem um
shell para onde voltar, então a janela pode fechar. A sessão continua viva, mas é preciso abrir um
terminal, montar o mesmo ambiente e rodar `claude agents` para voltar a ela.

O Moorkeep segura a janela: quando o `claude` sai, ele volta a um menu, percebe que a sessão foi
para segundo plano e abre o [Agent View](https://code.claude.com/docs/en/agent-view). A
[explicação técnica](docs/background-sessions.md) mostra como ele distingue o `/bg` do atalho de
seta para a esquerda.

## Funcionalidades

- **Menu que permanece aberto** quando o `claude` sai, normalmente ou com erro.
- **Comandos nativos de sessão**, uma tecla cada: Agent View, nova, continuar, retomar, anexar.
- **Pastas de trabalho**: escolha, cole ou arraste; pastas recentes por perfil.
- **Sessões simultâneas** em novas abas do Windows Terminal, ou em novas janelas sem ele.
- **Perfis** ligados ao `CLAUDE_CONFIG_DIR`, escolhidos explicitamente, nunca alternados sozinhos.
- **Modo direto** pelo PowerShell: `moorkeep.ps1 exec <qualquer coisa>` entrega os argumentos ao `claude` sem alterar.
- **Instalação reversível**: pastas versionadas, versão anterior mantida, backup de atalhos e
  desinstalação segura.
- Interface em inglês e português do Brasil.

O Moorkeep usa apenas comandos documentados do `claude`. Não modifica o Claude Code, não lê
credenciais nem históricos, não envia dados a lugar nenhum e não passa modelo, esforço, idioma ou
permissões por parâmetro: isso continua vindo das suas configurações do Claude Code.

## Requisitos

| Requisito | Observação |
| --- | --- |
| Windows 10 1809 ou mais recente, ou Windows 11 | Veja o que foi de fato testado na [matriz de compatibilidade](docs/testing.md#compatibility). |
| Windows PowerShell 5.1 | Já vem no Windows. O atalho instalado usa essa versão. |
| Claude Code | Instale pelas [instruções oficiais](https://code.claude.com/docs/en/setup). |
| Windows Terminal | Opcional; permite abas. |

Não precisa de administrador nem de módulos PowerShell de terceiros para funcionar.

## Instalação

1. Na [versão mais recente](https://github.com/Pedro-Benitah/moorkeep/releases/latest), baixe
   `moorkeep-<versão>.zip` e `SHA256SUMS.txt` para a mesma pasta.
2. No PowerShell, nessa pasta, confira o download. Os dois hashes precisam ser iguais:

   ```powershell
   (Get-FileHash .\moorkeep-0.1.1.zip -Algorithm SHA256).Hash.ToLower()
   Get-Content .\SHA256SUMS.txt
   ```

   Com o GitHub CLI também dá para conferir onde o pacote foi gerado:
   `gh attestation verify .\moorkeep-0.1.1.zip --repo Pedro-Benitah/moorkeep`

3. Só depois de conferir, remova a marca de "baixado da internet" e extraia:

   ```powershell
   Unblock-File .\moorkeep-0.1.1.zip
   Expand-Archive .\moorkeep-0.1.1.zip -DestinationPath .
   ```

4. Veja a prévia e instale:

   ```powershell
   powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.1\scripts\Install.ps1 -DesktopShortcut -Language pt-BR -WhatIf
   powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.1\scripts\Install.ps1 -DesktopShortcut -Language pt-BR
   ```

5. Confira a instalação:

   ```powershell
   & "$env:LOCALAPPDATA\Programs\Moorkeep\moorkeep.cmd" doctor
   ```

O `-ExecutionPolicy RemoteSigned` vale só para aquele processo. A política da máquina e do usuário
não mudam, e o lançador instalado não repassa a política dele ao `claude`. Os scripts não são
assinados: uma Política de Grupo que exija assinatura vai bloqueá-los.

## Uso

Clique duas vezes no atalho **Moorkeep** ou rode `moorkeep.cmd` na pasta de instalação.

| Tecla | Ação | Executa |
| --- | --- | --- |
| Enter | Agent View | `claude agents` |
| N | Nova sessão | `claude` |
| C | Continuar a conversa mais recente da pasta | `claude --continue` |
| R | Retomar pela lista nativa | `claude --resume` |
| A | Anexar a uma sessão em segundo plano | `claude attach <id>` |
| P | Trocar a pasta de trabalho | |
| T | Outra aba ou janela do Moorkeep | |
| F | Trocar de perfil (aparece quando há mais de um) | |
| S | PowerShell com o perfil aplicado | |
| ? / X | Ajuda / sair | |

O `exec` funciona apenas pelo `moorkeep.ps1`. Um arquivo `.cmd` não consegue repassar argumentos
com segurança: o `cmd.exe` os relê, e um texto com `&`, `|`, `%` ou aspas poderia executar
comandos ou chegar alterado. Por isso o `moorkeep.cmd` recusa o `exec`.

```powershell
& "$env:LOCALAPPDATA\Programs\Moorkeep\moorkeep.ps1" exec agents --json
```

O [guia de uso](docs/usage.pt-BR.md) traz a linha de comando, os perfis, a atualização, o rollback,
a desinstalação e a solução de problemas.

## Limitações conhecidas

- Fechar a janela com uma sessão em primeiro plano encerra aquele processo; a conversa continua
  disponível para retomar. Para ela seguir trabalhando, use antes `/bg` ou a seta para a esquerda.
- A distinção entre `/bg` e a seta usa a idade da nova sessão em segundo plano (15 segundos). Se
  falhar, aparece apenas um aviso; pressione Enter para abrir o Agent View.
- Se outra janela criar, no mesmo instante, uma sessão em segundo plano na mesma pasta, o Moorkeep
  pode atribuí-la à sessão que você acabou de deixar.
- Com um `claude.cmd` instalado via npm, argumentos com `" & | < > ^ % !` são recusados, porque o
  `cmd.exe` não consegue repassá-los com segurança. O `claude.exe` nativo não tem esse limite.
- Uma nova aba do Windows Terminal mantém o perfil, a pasta dele e as regras de isolamento, mas
  recebe o restante do ambiente do Windows Terminal, não da janela em que você pressionou `T`.
- Somente Windows. macOS, Linux e WSL estão fora do escopo.

## Testes, contribuição e segurança

Os testes usam um `claude` simulado, sem conta e sem consumo de IA. Veja
[testing](docs/testing.md), [CONTRIBUTING](CONTRIBUTING.md) e a [política de segurança](SECURITY.md).
Relate vulnerabilidades em privado.

## Como foi construído

O Moorkeep foi desenvolvido com assistência de IA: quem mantém o projeto definiu o problema, os
requisitos e os critérios de aceite, e um agente de código (Claude Code) escreveu o código, os
testes e a documentação. O que o projeto afirma se limita ao que os testes e as
[notas de compatibilidade](docs/testing.md) demonstram.

## Licença

[MIT](LICENSE)
