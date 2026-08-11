# ZBASISCHECK — Check List Diário de Basis (automação + e-mail)

**Programa:** `ZBASISCHECK` (SE38) · **Transação:** `ZBASISCHECK` (SE93)
**Desenvolvedor:** RPIASSI - Rafael Piassi
**Base:** documento *Check_List_SAP_AMS* (33 itens, ambiente PRD)

Automatiza o check list diário que o Basis executa manualmente, exibe o
diagnóstico em ALV na execução online e envia o mesmo diagnóstico por
e-mail (HTML + anexo CSV opcional), inclusive quando agendado em job.

O próprio programa **inicia, para e mostra a situação do job diário**
pela tela de seleção (padrão: todo dia às **06:00** para
**TI@EMPRESA.COM.BR**) — sem SM36 e sem variante.

---

## 1. O que cada item faz

| # | Transação | Como é apurado | Automático |
|---|-----------|----------------|:---:|
| 01 | SM51 | `TH_SERVER_LIST` + ping em cada instância via `TH_WPINFO` | ✅ |
| 02 | DB02/DB13 | TBTCO: última execução concluída dos jobs `DBA:*` + agendamentos futuros | ✅ |
| 03 | DB02 | Native SQL por banco (Oracle / HANA / MSSQL / DB6) — maior % de ocupação | ✅¹ |
| 04 | SM50/SM66 | `TH_WPINFO` em todas as instâncias, processos acima de N segundos | ✅ |
| 05 | DB13 | TBTCO: jobs de banco cancelados/concluídos na janela | ✅ |
| 06 | SM21 | `SUBMIT RSLG0000` com variante + varredura por palavras-chave | ✅² |
| 07 | SM12 | `ENQUEUE_READ`, locks mais antigos que N minutos | ✅ |
| 08 | SM13 | Contagem da VBHDR (registros de update pendentes) | ✅ |
| 09 | SM37 | TBTCO status `A` (cancelado) na janela | ✅ |
| 10 | ST22 | SNAP (dumps) na janela | ✅ |
| 11 | SP01 | TSP01 — total e requisições com status de erro | ✅³ |
| 12 | STMS | TMSBUFFER — tamanho da fila e requests com RC ≥ 8 | ✅ |
| 13 | SM58 | ARFCSSTATE — LUWs pendentes e em `*FAIL*`/`*ERR*` | ✅ |
| 14 | SMQ1 | TRFCQOUT — filas fora de READY/RUNNING | ✅ |
| 15 | SMQ2 | TRFCQIN — filas fora de READY/RUNNING | ✅ |
| 16 | ST06 | `SXPG_COMMAND_EXECUTE` (comando externo SM49, ex.: `df -h`) | ✅² |
| 17 | SCC4 | T000: `CCCORACTIV = 2` e `CCNOCLIIND = 3` + "modificado por/em" | ✅ |
| 18 | SM04 | `TH_USER_LIST` — usuários e sessões abertas | ✅ |
| 19 | AL12 | — | ⚠️ manual |
| 20 | SICF | — | ⚠️ manual |
| 21 | SLG1 | BALHDR com `MSG_CNT_A`/`MSG_CNT_E` > 0 na janela | ✅ |
| 22 | SLG2 | BALHDR com `ALDATE_DEL` vencida | ✅ |
| 23 | SM56 | — | ⚠️ manual |
| 24 | SMICM | — | ⚠️ manual |
| 25 | SMLG | RZLLITAB × instâncias ativas (grupo apontando p/ servidor fora) | ✅ |
| 26 | SMMS | Message server respondeu à lista de instâncias | ✅ |
| 27 | ST02 | — | ⚠️ manual |
| 28 | ST04 | — | ⚠️ manual |
| 29 | ST05 | — | ⚠️ manual |
| 30 | RZ20 | — | ⚠️ manual |
| 31 | SMGW | — | ⚠️ manual |
| 32 | SXI_MONITOR | SXMSPMAST com `MSGSTATE` de erro (se o Integration Engine existir) | ✅ |
| 33 | SA38 | `SUBMIT SSF_ALERT_CERTEXPIRE` com variante | ✅² |

¹ Depende do banco e de o usuário do SAP ter *select* nas views do dicionário do banco (Oracle: `DBA_DATA_FILES`/`DBA_FREE_SPACE`).
² Só automatiza se a variante / o comando externo for informado na tela.
³ O campo de status varia por release; se não existir, o item vira "VERIFICAR MANUAL".

Os 9 itens ⚠️ **continuam aparecendo** no ALV e no e-mail com o status
`VERIFICAR MANUAL` e a transação a abrir — o check list permanece
completo. Cada um tem sua própria FORM (`f_chk_NN_*`), que é o ponto de
extensão para automatizá-lo depois.

### Status possíveis

| Código | Ícone | Significado |
|---|---|---|
| `OK` | 🟢 | Normal |
| `AL` | 🟡 | Alerta (fora do limite configurado) |
| `CR` | 🔴 | Crítico |
| `MN` | ⚪ | Verificar manualmente (sem coleta automática) |
| `NV` | ⚪ | Não verificado (tabela/FM indisponível no release) |

A **situação geral** é `CRITICO` se houver algum `CR`, `ATENCAO` se houver
algum `AL`, senão `NORMAL` — e vai no assunto do e-mail.

---

## 2. Instalação

1. **SE38** → criar o programa executável `ZBASISCHECK` e colar o fonte
   `ZBASISCHECK.ABAP`.
2. **SE38 → Ir para → Textos → Elementos de texto → Textos de seleção**:
   cadastrar os textos da seção 4 (ou marcar "Dicionário" onde houver
   elemento de dados) e ativar.
3. **SE93** → transação `ZBASISCHECK`, tipo *Report de programa*,
   programa `ZBASISCHECK` (marcar "Ignorar tela de seleção" apenas se for
   usar variante fixa).
4. Nenhum objeto DDIC precisa ser criado.

### Pré-requisitos de ambiente

- **SCOT/SAPconnect** configurado e o job de envio ativo (senão o e-mail
  fica preso na SOST).
- Autorizações de Basis para o usuário que executa/agenda (leitura de
  TBTCO, SNAP, T000, `TH_*`, `ENQUEUE_READ`).
- **Item 06:** criar na SA38 uma variante do `RSLG0000` (ex.: `ZBASIS_D`)
  com o período desejado (últimas 24h) e informá-la em *Variante SM21*.
- **Item 33:** criar variante do `SSF_ALERT_CERTEXPIRE` (ex.: `ZBASIS_D`)
  com os 30 dias de antecedência e informá-la em *Variante certificados*.
- **Item 16:** criar na **SM49** um comando externo (ex.: `ZDF` →
  `/bin/df` com parâmetro `-h`) e informar o nome em *Comando externo*.
  Sem isso o item fica como manual.

---

## 3. Parâmetros de tela

**Itens do check list a executar** — `s_item`: intervalo `01` a `33`
(default). Permite rodar só um subconjunto.

**Limites e critérios**

| Campo | Default | Uso |
|---|---|---|
| `p_wpsec` | 10800 | SM50 — tempo máximo de um processo (segundos) |
| `p_tsuso` | 90 | DB02 — % de ocupação que gera alerta (≥97% = crítico) |
| `p_dsklre` | 10 | ST06 — % livre mínimo em disco (<3% = crítico) |
| `p_bkphrs` | 26 | Horas máximas desde o último backup concluído |
| `p_jobbkp` | `DBA:*` | Máscara dos jobs de banco (itens 02 e 05) |
| `p_jobdia` | 1 | Janela em dias (jobs, dumps, logs, XML) |
| `p_lckmin` | 120 | SM12 — idade (minutos) a partir da qual o lock é "antigo" |
| `p_updqtd` | 0 | SM13 — updates pendentes tolerados |
| `p_dmpqtd` | 0 | ST22 — dumps tolerados |
| `p_rfcmin` | 30 | SM58 — idade mínima considerada |
| `p_qrfcqt` | 0 | SMQ1/SMQ2 — filas em erro toleradas |
| `p_sesmax` | 300 | SM04 — sessões abertas toleradas |
| `p_slgexp` | 1000 | SLG2 — logs expirados tolerados |
| `p_maxdet` | 50 | Linhas de detalhe por item (ALV, e-mail e CSV) |

**Sub-relatórios e comandos externos** — `p_prg21`/`p_var21`,
`p_prgcrt`/`p_varcrt`, `p_cmddf`/`p_cmdpar` (ver pré-requisitos).

**E-mail** — `p_email` (enviar), `s_dest` (destinatários, múltiplos —
já vem com **TI@EMPRESA.COM.BR**), `p_reme` (remetente
alternativo), `p_assun` (assunto), `p_soerr` (**só enviar quando houver
pendência**), `p_anexo` (anexar CSV).

**Saída** — `p_alv` (ALV na execução online; em background sai sempre a
lista clássica no spool).

**Agendamento automático (job diário)**

| Campo | Default | Uso |
|---|---|---|
| `p_jname` | `ZBASISCHECK_DIARIO` | Nome do job na SM37 |
| `p_jdate` | dia seguinte | Data da 1ª execução |
| `p_jtime` | `06:00:00` | Hora da execução |
| `p_jdias` | 1 | Repete a cada N dias (1 = todo dia) |
| `p_jclas` | `A` | Classe do job (SM36) |

Três botões no mesmo bloco: **Iniciar job diário**, **Parar job diário**
e **Situação do job** (ver seção 5).

---

## 4. Textos de seleção (SE38 → Textos de seleção)

```
S_ITEM   Itens do check list (01 a 33)
P_WPSEC  Tempo maximo de processo (s)
P_TSUSO  Ocupacao maxima tablespace (%)
P_DSKLRE Espaco livre minimo em disco (%)
P_BKPHRS Horas desde o ultimo backup
P_JOBBKP Mascara dos jobs de banco
P_JOBDIA Janela de analise (dias)
P_LCKMIN Idade maxima de lock (min)
P_UPDQTD Updates pendentes tolerados
P_DMPQTD Dumps tolerados
P_RFCMIN Idade minima tRFC (min)
P_QRFCQT Filas qRFC em erro toleradas
P_SESMAX Sessoes abertas toleradas
P_SLGEXP Logs expirados tolerados
P_MAXDET Linhas de detalhe por item
P_PRG21  Programa do log do sistema
P_VAR21  Variante do log do sistema
P_PRGCRT Programa de certificados
P_VARCRT Variante de certificados
P_CMDDF  Comando externo (SM49) de disco
P_CMDPAR Parametros do comando externo
P_EMAIL  Enviar por e-mail
S_DEST   Destinatarios
P_REME   Remetente (opcional)
P_ASSUN  Assunto
P_SOERR  Enviar somente com pendencia
P_ANEXO  Anexar CSV
P_ALV    Exibir ALV
P_JNAME  Nome do job
P_JDATE  Data da 1a execucao
P_JTIME  Hora da execucao
P_JDIAS  Repetir a cada (dias)
P_JCLAS  Classe do job
```

---

## 5. Agendamento diário (na própria tela)

O programa agenda o job sozinho — não é preciso ir na SM36 nem criar
variante. No bloco **Agendamento automático (job diário)**:

| Botão | O que faz |
|---|---|
| **Iniciar job diário** | Cria o job periódico com a **seleção que está na tela**, começando em `p_jdate`/`p_jtime` e repetindo a cada `p_jdias` dia(s). |
| **Parar job diário** | Interrompe a execução em andamento (`BP_JOB_ABORT`) e apaga os agendamentos futuros (`BP_JOB_DELETE`). O histórico permanece na SM37. |
| **Situação do job** | Popup com as últimas 50 ocorrências: nº do job, situação, data/hora planejada, data/hora real, periodicidade e usuário. |

Padrão: **amanhã às 06:00, todo dia**, enviando para
`TI@EMPRESA.COM.BR`.

Detalhes de comportamento:

- A seleção da tela vai inteira para o job (`RS_REFRESH_FROM_SELECTOPTIONS`
  + `SUBMIT ... WITH SELECTION-TABLE ... VIA JOB`). Ajuste limites,
  variantes e destinatários **antes** de clicar em Iniciar.
- No job, `p_email` é forçado para `X` e `p_alv` é desligado (background
  não tem SAPGUI; a lista clássica fica no spool como evidência).
- Destinatários, remetente, assunto e parâmetros do comando externo são
  repassados fora da tabela de seleção — o `RSPARAMS` corta em 45
  caracteres e truncaria os e-mails em silêncio.
- Não deixa agendar dois jobs com o mesmo nome (evita e-mail duplicado):
  pare antes de reagendar.
- Não deixa agendar com data/hora no passado.
- Os botões **não** executam o check list; apenas administram o job.
- Como o job é periódico (`prddays`), ele se reagenda sozinho a cada
  execução — só para quando alguém clicar em Parar (ou apagar na SM37).

---

## 6. Diagnóstico na execução online

- ALV com semáforo por item, cor de fundo por status, cabeçalho com
  sistema/mandante/host, data-hora-usuário e resumo dos contadores.
- **Duplo clique na linha** abre um popup com as linhas de detalhe do
  item (locks, jobs cancelados, dumps, tablespaces, filas etc.).
- Exportação padrão do ALV (Excel, layout, filtros).

---

## 7. Notas de implementação

- Todas as leituras "de Basis" passam por verificação prévia no
  dicionário (`DD02L`/`DD03L`/`TFDIR`/`TRDIR`/`VARID`) e por chamada
  dinâmica com `PARAMETER-TABLE` dentro de `TRY/CATCH cx_root` — se a
  tabela, o campo, o FM ou a variante não existirem no release, o item
  cai para `NAO VERIFICADO` em vez de dar dump.
- Leituras dinâmicas usam `SELECT ... ENDSELECT` com corte por
  `p_maxdet`/limite interno, evitando varreduras completas em tabelas
  grandes (SNAP, BALHDR, TSP01).
- O item 08 (SM13) conta a VBHDR **no mandante corrente**; para conferir
  todos os mandantes, executar em cada um ou ajustar a FORM
  `f_chk_08_sm13`.
- O corpo do e-mail é montado em HTML com quebra segura em 255
  caracteres (sempre em espaço, nunca no meio de uma tag).

## 8. Pendências

- [ ] Criar programa/transação e ativar no SAP
- [ ] Cadastrar textos de seleção
- [ ] Criar variantes `RSLG0000` e `SSF_ALERT_CERTEXPIRE`
- [ ] Criar comando externo de disco na SM49 (item 16)
- [ ] Iniciar o job diário pelo botão da tela (06:00) e conferir na SM37
- [ ] Confirmar recebimento em TI@EMPRESA.COM.BR (SOST/SCOT)
- [ ] Validar limites com o Basis (Wilson) e ajustar defaults
