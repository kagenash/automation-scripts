🇧🇷 **Português** | 🇺🇸 [English](README.en.md)

# automation-scripts

Scripts de automação para manutenção Linux, recuperação de PostgreSQL, otimização Windows, configuração SSH e ITSM (Cherwell) — Bash & PowerShell.

## Scripts

| Script | Descrição | Docs |
|---|---|---|
| [`orl-linux-maintenance.sh`](linux-maintenance/orl-linux-maintenance.sh) | Manutenção e otimização de sistemas Linux (kernel tuning, I/O, cache) | [README](linux-maintenance/README.md) |
| [`psql-emergency-recovery.sh`](postgresql-recovery/psql-emergency-recovery.sh) | Recuperação de emergência para PostgreSQL com zero tolerância a downtime | [README](postgresql-recovery/README.md) |
| [`windows-maintenance.ps1`](windows-maintenance/windows-maintenance.ps1) | Manutenção profunda de sistemas Windows com 28 etapas automatizadas | [README](windows-maintenance/README.md) |
| [`solid-mass-deploy.ps1`](mass-deploy/solid-mass-deploy.ps1) | Deploy em massa via SSH com interface gráfica e execução paralela via Runspaces | [README](mass-deploy/README.md) |
| [`ssh-setup.ps1`](ssh-setup/ssh-setup.ps1) | Configuração automatizada de ambiente SSH no Windows com ProxyJump | [README](ssh-setup/README.md) |
| [`cherwell-automation/`](cherwell-automation/) | **Apenas teste e estudo.** Kit para Cherwell Service Management: relatório semanal com e-mail, respostas padrão, checagem de host, validação de CSV e REST API | [README](cherwell-automation/README.md) |

## Stack

- **Bash** — scripts Linux com `set -euo pipefail`, readonly globals e reversibilidade total
- **PowerShell** — automação Windows com GUI nativa, Runspaces, manipulação de registro, REST API e Outlook via COM

## Testes

Os scripts atuam sobre estado de sistema (kernel, serviços, banco de dados, registro) e não são unit-testáveis no sentido tradicional. A validação automatizada aqui é de **sintaxe/parse**: garante que nenhum script tenha erro de sintaxe antes de ser distribuído.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\test_syntax.ps1   # Windows PowerShell 5.1
pwsh -File ./tests/test_syntax.ps1                                          # ou PowerShell 7+
```

## Estrutura

```
automation-scripts/
├── linux-maintenance/
│   ├── orl-linux-maintenance.sh
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── postgresql-recovery/
│   ├── psql-emergency-recovery.sh
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── windows-maintenance/
│   ├── windows-maintenance.ps1
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── mass-deploy/
│   ├── solid-mass-deploy.ps1
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── ssh-setup/
│   ├── ssh-setup.ps1
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── cherwell-automation/
│   ├── exemplos/
│   │   ├── catalogo_com_erros.csv
│   │   └── incidentes_exemplo.csv
│   ├── cherwell-api-export.ps1
│   ├── cherwell-csv-check.ps1
│   ├── cherwell-host-check.ps1
│   ├── cherwell-reply-template.ps1
│   ├── cherwell-weekly-report.ps1
│   ├── LICENSE
│   ├── README.en.md
│   └── README.md
├── tests/
│   └── test_syntax.ps1
├── LICENSE
├── README.en.md
└── README.md
```

Cada pasta é autocontida: script, documentação em português e inglês (uso, requisitos e notas técnicas) e LICENSE. Os scripts de `cherwell-automation/` são apenas para teste e estudo.

## Licença

MIT — use, adapte e compartilhe à vontade.
