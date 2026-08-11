*&---------------------------------------------------------------------*
*& Report  ZBASISCHECK
*& Check List Diario de Basis - SAP ECC (automacao + envio por e-mail)
*& Transacao: ZBASISCHECK
*& Desenvolvedor: RPIASSI - Rafael Piassi
*&---------------------------------------------------------------------*
*& Objetivo:
*&   Automatizar o "Check List Diario - Sistemas SAP" (33 itens) que hoje
*&   e executado manualmente pelo Basis, apresentando o diagnostico em
*&   ALV na execucao online e enviando o mesmo diagnostico por e-mail
*&   (HTML + anexo CSV opcional), inclusive quando agendado em job.
*&
*&   A propria tela inicia, para e mostra a situacao do job diario
*&   (default: todo dia as 06:00 para TI@EMPRESA.COM.BR), sem
*&   precisar de SM36 nem de variante - ver bloco "Agendamento
*&   automatico" e as FORMs f_job_* no final do programa.
*&
*& Itens do check list (referencia do documento):
*&   01 SM51   Status do sistema / servidores de aplicacao
*&   02 DB02   Backups (agendamentos e ultima execucao)
*&   03 DB02   Tablespaces / espaco no banco de dados
*&   04 SM50   Processos com tempo de execucao acima do limite
*&   05 DB13   Jobs de banco de dados
*&   06 SM21   Log do sistema                       (via variante - opc.)
*&   07 SM12   Locks antigos
*&   08 SM13   Updates nao concluidos
*&   09 SM37   Jobs cancelados
*&   10 ST22   Dumps
*&   11 SP01   Spool de impressao
*&   12 STMS   Filas de importacao
*&   13 SM58   Erros de tRFC
*&   14 SMQ1   Filas de saida (qRFC)
*&   15 SMQ2   Filas de entrada (qRFC)
*&   16 ST06   Area livre em disco    (via comando externo SM49 - opc.)
*&   17 SCC4   Mandante aberto/fechado
*&   18 SM04   Usuarios e sessoes
*&   19 AL12   Buffers (hit ratio)                          [manual]
*&   20 SICF   Servicos HTTP                                [manual]
*&   21 SLG1   Logs de aplicacao com erro
*&   22 SLG2   Logs de aplicacao expirados
*&   23 SM56   Buffer de intervalo de numeracao             [manual]
*&   24 SMICM  Monitor ICM                                  [manual]
*&   25 SMLG   Grupos de logon
*&   26 SMMS   Servidor de mensagens
*&   27 ST02   Buffers                                      [manual]
*&   28 ST04   Performance do banco                         [manual]
*&   29 ST05   Traces ativos                                [manual]
*&   30 RZ20   Monitoramento CCMS                           [manual]
*&   31 SMGW   Monitor de gateway                           [manual]
*&   32 SXI_MONITOR  Mensagens XML com erro
*&   33 SA38   Validade de certificados     (via variante - opcional)
*&
*&   Os itens marcados como [manual] nao possuem API liberada/estavel em
*&   todos os releases; eles continuam aparecendo no relatorio e no
*&   e-mail com o status "VERIFICAR MANUAL" e a transacao a ser aberta,
*&   de forma que o check list permanece completo. Cada item tem a sua
*&   propria FORM (f_chk_NN_*), que e o ponto de extensao caso no futuro
*&   se queira automatiza-lo.
*&
*& Premissas tecnicas:
*&   - Nenhum objeto DDIC novo e necessario (somente SE38 + SE93).
*&   - Todas as leituras de tabelas/FMs "de Basis" sao feitas de forma
*&     dinamica e protegidas por TRY/CATCH e por verificacao previa no
*&     dicionario (DD02L/DD03L/TFDIR): se algo nao existir no release,
*&     o item fica com status "NAO VERIFICADO" - nunca gera dump.
*&   - E-mail enviado via CL_BCS (exige SAPconnect/SCOT configurado e o
*&     job de envio SAPconnect ativo).
*&---------------------------------------------------------------------*
REPORT zbasischeck NO STANDARD PAGE HEADING LINE-SIZE 255.

TYPE-POOLS: icon, abap.

" sscrfields e necessaria para ler o codigo de funcao dos pushbuttons do
" bloco de agendamento (Iniciar / Parar / Situacao do job) no evento
" AT SELECTION-SCREEN.
TABLES sscrfields.

"======================================================================
" Tipos locais
"======================================================================
TYPES:
  ty_where TYPE c LENGTH 72,
  tt_where TYPE TABLE OF ty_where,
  ty_c255  TYPE c LENGTH 255,

  " Linha do diagnostico (uma por item do check list)
  BEGIN OF ty_res,
    item      TYPE n LENGTH 2,       "Item do check list
    tcode     TYPE c LENGTH 20,      "Transacao / programa
    tarefa    TYPE c LENGTH 60,      "Descricao da tarefa
    icone     TYPE c LENGTH 4,       "Semaforo
    status    TYPE c LENGTH 2,       "OK / AL / CR / MN / NV
    status_tx TYPE c LENGTH 18,      "Texto do status
    apurado   TYPE c LENGTH 70,      "Valor apurado
    limite    TYPE c LENGTH 30,      "Limite/criterio usado
    qtde      TYPE i,                "Quantidade de ocorrencias
    detalhe   TYPE c LENGTH 200,     "Resumo textual
    t_color   TYPE lvc_t_scol,       "Cor da linha (ALV)
  END OF ty_res,

  " Linhas de detalhe (drill-down / e-mail)
  BEGIN OF ty_det,
    item  TYPE n LENGTH 2,
    seq   TYPE i,
    texto TYPE c LENGTH 200,
  END OF ty_det,

  " Situacao do job de agendamento (botao "Situacao do job")
  BEGIN OF ty_job,
    jobcount TYPE btcjobcnt,         "Nr. do job (SM37)
    situacao TYPE c LENGTH 22,       "Status por extenso
    sdldata  TYPE sy-datum,          "Data planejada
    sdlhora  TYPE sy-uzeit,          "Hora planejada
    exedata  TYPE sy-datum,          "Data da execucao real
    exehora  TYPE sy-uzeit,          "Hora da execucao real
    periodo  TYPE c LENGTH 20,       "Periodicidade
    usuario  TYPE sy-uname,          "Usuario do step
  END OF ty_job.

"======================================================================
" Constantes de status
"======================================================================
CONSTANTS:
  c_ok TYPE c LENGTH 2 VALUE 'OK',   "Normal
  c_al TYPE c LENGTH 2 VALUE 'AL',   "Alerta
  c_cr TYPE c LENGTH 2 VALUE 'CR',   "Critico
  c_mn TYPE c LENGTH 2 VALUE 'MN',   "Verificar manualmente
  c_nv TYPE c LENGTH 2 VALUE 'NV'.   "Nao verificado (API indisponivel)

"======================================================================
" Variaveis globais
"======================================================================
DATA:
  gt_res    TYPE TABLE OF ty_res,
  gs_res    TYPE ty_res,
  gt_det    TYPE TABLE OF ty_det,
  gs_det    TYPE ty_det,
  gt_srv    TYPE REF TO data,        "Lista de servidores (MSXXLIST)
  gv_srv_ok TYPE c LENGTH 1,
  gv_n_ok   TYPE i,
  gv_n_al   TYPE i,
  gv_n_cr   TYPE i,
  gv_n_mn   TYPE i,
  gv_n_nv   TYPE i,
  gv_verd   TYPE c LENGTH 20,        "Veredito geral
  gt_html   TYPE soli_tab,
  gt_csv    TYPE soli_tab,
  gv_msg    TYPE string,
  gv_dbsys  TYPE c LENGTH 10.

" Host variables usadas pelo Native SQL (item 03)
DATA:
  gv_ts_name TYPE c LENGTH 40,
  gv_ts_pct  TYPE p LENGTH 8 DECIMALS 2,
  gt_ts      TYPE TABLE OF ty_c255,
  gv_ts_max  TYPE p LENGTH 8 DECIMALS 2,
  gv_ts_top  TYPE c LENGTH 40,
  gv_ts_cnt  TYPE i.

" Campos de referencia da tela de selecao
DATA:
  gv_item TYPE n LENGTH 2,
  gv_mail TYPE c LENGTH 60.

" 'X' quando a tela executou uma acao de job (Iniciar/Parar/Situacao).
" Serve para o START-OF-SELECTION nao rodar o check list logo em seguida:
" quem clicou no botao queria administrar o agendamento, nao executar.
DATA gv_jobcmd TYPE c LENGTH 1.

"======================================================================
" Tratamento de eventos do ALV (duplo clique -> detalhes do item)
"======================================================================
CLASS lcl_handler DEFINITION.
  PUBLIC SECTION.
    CLASS-METHODS on_double_click
      FOR EVENT double_click OF cl_salv_events_table
      IMPORTING row column.
ENDCLASS.

CLASS lcl_handler IMPLEMENTATION.
  METHOD on_double_click.
    DATA: ls_lin TYPE ty_res.
    READ TABLE gt_res INTO ls_lin INDEX row.
    IF sy-subrc = 0.
      PERFORM f_popup_detalhe USING ls_lin.
    ENDIF.
  ENDMETHOD.
ENDCLASS.

"======================================================================
" Tela de selecao
"======================================================================
SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE tit_b1.
  SELECT-OPTIONS s_item FOR gv_item DEFAULT '01' TO '33'.
SELECTION-SCREEN END OF BLOCK b1.

SELECTION-SCREEN BEGIN OF BLOCK b2 WITH FRAME TITLE tit_b2.
  PARAMETERS: p_wpsec  TYPE i DEFAULT 10800,          "SM50 (segundos)
              p_tsuso  TYPE i DEFAULT 90,             "DB02 (% ocupacao)
              p_dsklre TYPE i DEFAULT 10,             "ST06 (% livre min)
              p_bkphrs TYPE i DEFAULT 26,             "Backup (horas)
              p_jobbkp TYPE btcjob DEFAULT 'DBA:*',   "Mascara jobs DB
              p_jobdia TYPE i DEFAULT 1,              "Janela (dias)
              p_lckmin TYPE i DEFAULT 120,            "SM12 (minutos)
              p_updqtd TYPE i DEFAULT 0,              "SM13 (qtde max)
              p_dmpqtd TYPE i DEFAULT 0,              "ST22 (qtde max)
              p_rfcmin TYPE i DEFAULT 30,             "SM58 (minutos)
              p_qrfcqt TYPE i DEFAULT 0,              "SMQ1/2 (qtde max)
              p_sesmax TYPE i DEFAULT 300,            "SM04 (sessoes)
              p_slgexp TYPE i DEFAULT 1000,           "SLG2 (qtde max)
              p_maxdet TYPE i DEFAULT 50.             "Detalhes por item
SELECTION-SCREEN END OF BLOCK b2.

SELECTION-SCREEN BEGIN OF BLOCK b3 WITH FRAME TITLE tit_b3.
  PARAMETERS: p_prg21  TYPE sy-repid DEFAULT 'RSLG0000',
              p_var21  TYPE c LENGTH 14,
              p_prgcrt TYPE sy-repid DEFAULT 'SSF_ALERT_CERTEXPIRE',
              p_varcrt TYPE c LENGTH 14,
              p_cmddf  TYPE c LENGTH 30,              "Comando SM49 (df)
              p_cmdpar TYPE c LENGTH 60.
SELECTION-SCREEN END OF BLOCK b3.

SELECTION-SCREEN BEGIN OF BLOCK b4 WITH FRAME TITLE tit_b4.
  PARAMETERS p_email AS CHECKBOX DEFAULT 'X'.
  " Destinatario padrao: caixa da TI (o check list diario e do time, nao
  " de uma pessoa). Outros enderecos podem ser acrescentados na tela.
  SELECT-OPTIONS s_dest FOR gv_mail
                 DEFAULT 'TI@EMPRESA.COM.BR' NO INTERVALS.
  PARAMETERS: p_reme  TYPE c LENGTH 60,
              p_assun TYPE so_obj_des DEFAULT 'Check List Diario SAP',
              p_soerr AS CHECKBOX DEFAULT space,
              p_anexo AS CHECKBOX DEFAULT 'X'.
SELECTION-SCREEN END OF BLOCK b4.

SELECTION-SCREEN BEGIN OF BLOCK b5 WITH FRAME TITLE tit_b5.
  PARAMETERS p_alv AS CHECKBOX DEFAULT 'X'.
SELECTION-SCREEN END OF BLOCK b5.

"======================================================================
" Agendamento automatico (job periodico que roda este mesmo programa)
"----------------------------------------------------------------------
" Os tres botoes NAO executam o check list: apenas criam, cancelam ou
" consultam o job. O job herda a selecao atual da tela (nao e preciso
" criar variante) e roda em background enviando o e-mail.
"======================================================================
SELECTION-SCREEN BEGIN OF BLOCK b6 WITH FRAME TITLE tit_b6.
  PARAMETERS: p_jname TYPE btcjob DEFAULT 'ZBASISCHECK_DIARIO',
              p_jdate TYPE sy-datum,                  "1a execucao (default: amanha)
              p_jtime TYPE sy-uzeit DEFAULT '060000', "06:00 da manha
              p_jdias TYPE i        DEFAULT 1,        "repete a cada N dias
              p_jclas TYPE tbtco-jobclass DEFAULT 'A'. "classe do job (SM36)
  SELECTION-SCREEN SKIP.
  SELECTION-SCREEN BEGIN OF LINE.
    SELECTION-SCREEN PUSHBUTTON  1(25) btn_jini USER-COMMAND ujin.
    SELECTION-SCREEN PUSHBUTTON 28(25) btn_jpar USER-COMMAND ujpa.
    SELECTION-SCREEN PUSHBUTTON 55(25) btn_jsit USER-COMMAND ujsi.
  SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN END OF BLOCK b6.

"======================================================================
" Inicializacao
"======================================================================
INITIALIZATION.
  tit_b1 = 'Itens do check list a executar'.
  tit_b2 = 'Limites e criterios de avaliacao'.
  tit_b3 = 'Sub-relatorios e comandos externos (opcionais)'.
  tit_b4 = 'Envio por e-mail'.
  tit_b5 = 'Saida'.
  tit_b6 = 'Agendamento automatico (job diario)'.

  btn_jini = 'Iniciar job diario'.
  btn_jpar = 'Parar job diario'.
  btn_jsit = 'Situacao do job'.

  " Primeira execucao proposta: dia seguinte as 06:00 (p_jtime ja nasce
  " com 06:00). Amanha em vez de hoje para o job nunca nascer com
  " data/hora no passado - o que faria o JOB_CLOSE rodar na hora.
  p_jdate = sy-datum + 1.

"======================================================================
" Botoes do bloco de agendamento
"======================================================================
AT SELECTION-SCREEN.
  " Limpo a cada round trip da tela: no clique em "Executar" o check list
  " tem de rodar normalmente.
  CLEAR gv_jobcmd.

  CASE sscrfields-ucomm.
    WHEN 'UJIN'.
      gv_jobcmd = 'X'.
      PERFORM f_job_agendar.
    WHEN 'UJPA'.
      gv_jobcmd = 'X'.
      PERFORM f_job_parar.
    WHEN 'UJSI'.
      gv_jobcmd = 'X'.
      PERFORM f_job_situacao.
  ENDCASE.

"======================================================================
" Processamento
"======================================================================
START-OF-SELECTION.
  " Acao de job ja tratada em AT SELECTION-SCREEN: sem lista gerada o
  " sistema volta para a tela de selecao com a mensagem do resultado.
  IF gv_jobcmd = 'X'.
    RETURN.
  ENDIF.

  PERFORM f_executar.
  PERFORM f_resumo.
  IF p_email = 'X'.
    PERFORM f_enviar_email.
  ENDIF.
  IF sy-batch IS INITIAL AND p_alv = 'X'.
    PERFORM f_exibir_alv.
  ELSE.
    PERFORM f_exibir_lista.
  ENDIF.

"======================================================================
"  E X E C U C A O   D O S   C H E C K S
"======================================================================
FORM f_executar.

  gv_dbsys = sy-dbsys.
  TRANSLATE gv_dbsys TO UPPER CASE.

  PERFORM f_chk_01_sm51.
  PERFORM f_chk_02_backup.
  PERFORM f_chk_03_tablespace.
  PERFORM f_chk_04_sm50.
  PERFORM f_chk_05_db13.
  PERFORM f_chk_06_sm21.
  PERFORM f_chk_07_sm12.
  PERFORM f_chk_08_sm13.
  PERFORM f_chk_09_sm37.
  PERFORM f_chk_10_st22.
  PERFORM f_chk_11_sp01.
  PERFORM f_chk_12_stms.
  PERFORM f_chk_13_sm58.
  PERFORM f_chk_14_smq1.
  PERFORM f_chk_15_smq2.
  PERFORM f_chk_16_st06.
  PERFORM f_chk_17_scc4.
  PERFORM f_chk_18_sm04.
  PERFORM f_chk_19_al12.
  PERFORM f_chk_20_sicf.
  PERFORM f_chk_21_slg1.
  PERFORM f_chk_22_slg2.
  PERFORM f_chk_23_sm56.
  PERFORM f_chk_24_smicm.
  PERFORM f_chk_25_smlg.
  PERFORM f_chk_26_smms.
  PERFORM f_chk_27_st02.
  PERFORM f_chk_28_st04.
  PERFORM f_chk_29_st05.
  PERFORM f_chk_30_rz20.
  PERFORM f_chk_31_smgw.
  PERFORM f_chk_32_sxmb.
  PERFORM f_chk_33_cert.

  SORT gt_res BY item.
  SORT gt_det BY item seq.

ENDFORM.

*&---------------------------------------------------------------------*
*& 01 - SM51 : disponibilidade do sistema / servidores de aplicacao
*&---------------------------------------------------------------------*
FORM f_chk_01_sm51.

  DATA: lv_ok    TYPE c LENGTH 1,
        lv_cnt   TYPE i,
        lv_bad   TYPE i,
        lv_name  TYPE string,
        lv_host  TYPE string,
        lv_txt   TYPE string,
        lr_wp    TYPE REF TO data,
        lv_wpok  TYPE c LENGTH 1.

  FIELD-SYMBOLS: <lt_srv> TYPE STANDARD TABLE,
                 <ls_srv> TYPE any.

  PERFORM f_exec_item USING '01' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_srv_list.

  IF gv_srv_ok IS INITIAL.
    PERFORM f_add USING '01' 'SM51' 'Verificar status do sistema'
                        c_nv '' 'Todos servidores ativos' 0
                        'Nao foi possivel ler a lista de servidores (TH_SERVER_LIST)'.
    EXIT.
  ENDIF.

  ASSIGN gt_srv->* TO <lt_srv>.

  LOOP AT <lt_srv> ASSIGNING <ls_srv>.
    lv_cnt = lv_cnt + 1.
    PERFORM f_comp USING <ls_srv> 'NAME' CHANGING lv_name.
    PERFORM f_comp USING <ls_srv> 'HOST' CHANGING lv_host.
    CLEAR lv_wpok.
    PERFORM f_wp_list USING lv_name CHANGING lr_wp lv_wpok.
    IF lv_wpok = 'X'.
      CONCATENATE 'Servidor ativo:' lv_name '/ host' lv_host
             INTO lv_txt SEPARATED BY space.
    ELSE.
      lv_bad = lv_bad + 1.
      CONCATENATE 'SEM RESPOSTA:' lv_name '/ host' lv_host
             INTO lv_txt SEPARATED BY space.
    ENDIF.
    PERFORM f_det USING '01' lv_txt.
  ENDLOOP.

  CLEAR lv_txt.
  IF lv_bad > 0.
    PERFORM f_num_txt USING lv_bad ' servidor(es) sem resposta' CHANGING lv_txt.
    PERFORM f_add USING '01' 'SM51' 'Verificar status do sistema'
                        c_cr lv_txt 'Todos servidores ativos' lv_bad
                        'Ha servidor de aplicacao nao respondendo - verificar SM51'.
  ELSE.
    PERFORM f_num_txt USING lv_cnt ' servidor(es) de aplicacao ativo(s)' CHANGING lv_txt.
    PERFORM f_add USING '01' 'SM51' 'Verificar status do sistema'
                        c_ok lv_txt 'Todos servidores ativos' lv_cnt
                        'Sistema disponivel'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& 02 - DB02/DB13 : backups (ultima execucao e agendamentos futuros)
*&---------------------------------------------------------------------*
FORM f_chk_02_backup.

  DATA: lv_ok    TYPE c LENGTH 1,
        lv_mask  TYPE btcjob,
        lv_dat   TYPE d,
        lv_min   TYPE i,
        lv_last  TYPE c LENGTH 30,
        lv_txt   TYPE string,
        lv_fut   TYPE i,
        lv_err   TYPE i,
        lv_apur  TYPE string,
        lv_stat  TYPE c LENGTH 2,
        lv_lastd TYPE d,
        lv_lastt TYPE t.

  TYPES: BEGIN OF ty_job,
           jobname   TYPE tbtco-jobname,
           jobcount  TYPE tbtco-jobcount,
           status    TYPE tbtco-status,
           sdlstrtdt TYPE tbtco-sdlstrtdt,
           sdlstrttm TYPE tbtco-sdlstrttm,
           strtdate  TYPE tbtco-strtdate,
           strttime  TYPE tbtco-strttime,
           enddate   TYPE tbtco-enddate,
           endtime   TYPE tbtco-endtime,
         END OF ty_job.

  DATA: lt_job TYPE TABLE OF ty_job,
        ls_job TYPE ty_job.

  PERFORM f_exec_item USING '02' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_mask = p_jobbkp.
  REPLACE ALL OCCURRENCES OF '*' IN lv_mask WITH '%'.
  IF lv_mask IS INITIAL.
    lv_mask = 'DBA:%'.
  ENDIF.

  lv_dat = sy-datum - 7.

  SELECT jobname jobcount status sdlstrtdt sdlstrttm
         strtdate strttime enddate endtime
    FROM tbtco
    INTO TABLE lt_job
   WHERE jobname LIKE lv_mask
     AND sdlstrtdt >= lv_dat.

  IF sy-subrc <> 0.
    PERFORM f_add USING '02' 'DB02/DB13' 'Verificar backups'
                        c_al '0 job de backup encontrado' 'Mascara do job' 0
                        'Nenhum job com a mascara informada nos ultimos 7 dias'.
    EXIT.
  ENDIF.

  SORT lt_job BY enddate DESCENDING endtime DESCENDING.

  LOOP AT lt_job INTO ls_job.
    CASE ls_job-status.
      WHEN 'F'.                       "Concluido
        IF lv_lastd IS INITIAL.
          lv_lastd = ls_job-enddate.
          lv_lastt = ls_job-endtime.
          CONCATENATE ls_job-jobname '-' 'concluido em'
                 INTO lv_txt SEPARATED BY space.
          WRITE ls_job-enddate TO lv_last DD/MM/YYYY.
          CONCATENATE lv_txt lv_last INTO lv_txt SEPARATED BY space.
          PERFORM f_det USING '02' lv_txt.
        ENDIF.
      WHEN 'A'.                       "Cancelado
        lv_err = lv_err + 1.
        CONCATENATE 'CANCELADO:' ls_job-jobname INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '02' lv_txt.
      WHEN 'S' OR 'Y' OR 'P'.         "Liberado / pronto / agendado
        IF ls_job-sdlstrtdt > sy-datum OR
         ( ls_job-sdlstrtdt = sy-datum AND ls_job-sdlstrttm > sy-uzeit ).
          lv_fut = lv_fut + 1.
        ENDIF.
    ENDCASE.
  ENDLOOP.

  IF lv_lastd IS INITIAL.
    lv_stat = c_cr.
    lv_apur = 'Sem execucao concluida nos ultimos 7 dias'.
  ELSE.
    PERFORM f_diff_min USING lv_lastd lv_lastt CHANGING lv_min.
    WRITE lv_lastd TO lv_last DD/MM/YYYY.
    CONCATENATE 'Ultimo backup concluido em' lv_last INTO lv_apur
           SEPARATED BY space.
    IF lv_min > ( p_bkphrs * 60 ).
      lv_stat = c_cr.
    ELSEIF lv_fut = 0 OR lv_err > 0.
      lv_stat = c_al.
    ELSE.
      lv_stat = c_ok.
    ENDIF.
  ENDIF.

  CLEAR lv_txt.
  PERFORM f_num_txt USING lv_fut ' agendamento(s) futuro(s)' CHANGING lv_txt.
  PERFORM f_det USING '02' lv_txt.

  IF lv_fut = 0 AND lv_stat = c_ok.
    lv_stat = c_al.
  ENDIF.

  PERFORM f_num_txt USING p_bkphrs 'h desde o ultimo backup' CHANGING lv_txt.
  PERFORM f_add USING '02' 'DB02/DB13' 'Verificar backups'
                      lv_stat lv_apur lv_txt lv_err
                      'Agendamentos e ultima execucao dos jobs de backup'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 03 - DB02 : ocupacao de tablespaces / espaco no banco
*&---------------------------------------------------------------------*
FORM f_chk_03_tablespace.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_txt  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_apur TYPE string,
        lv_lim  TYPE string,
        lx      TYPE REF TO cx_root,
        ls_ts   TYPE ty_c255.

  PERFORM f_exec_item USING '03' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  CLEAR: gt_ts, gv_ts_max, gv_ts_top, gv_ts_cnt.

  TRY.
      IF gv_dbsys CS 'ORA'.
        EXEC SQL PERFORMING f_ts_linha.
          SELECT T.TABLESPACE_NAME,
                 ROUND( ( T.BYTES - NVL( F.BYTES, 0 ) ) * 100 / T.BYTES, 2 )
            INTO :gv_ts_name, :gv_ts_pct
            FROM ( SELECT TABLESPACE_NAME, SUM( BYTES ) BYTES
                     FROM DBA_DATA_FILES GROUP BY TABLESPACE_NAME ) T,
                 ( SELECT TABLESPACE_NAME, SUM( BYTES ) BYTES
                     FROM DBA_FREE_SPACE GROUP BY TABLESPACE_NAME ) F
           WHERE T.TABLESPACE_NAME = F.TABLESPACE_NAME (+)
        ENDEXEC.
      ELSEIF gv_dbsys CS 'HDB'.
        EXEC SQL PERFORMING f_ts_linha.
          SELECT PATH, ROUND( USED_SIZE * 100 / TOTAL_SIZE, 2 )
            INTO :gv_ts_name, :gv_ts_pct
            FROM SYS.M_DISKS
           WHERE TOTAL_SIZE > 0
        ENDEXEC.
      ELSEIF gv_dbsys CS 'MSS'.
        EXEC SQL PERFORMING f_ts_linha.
          SELECT NAME,
                 ROUND( CAST( SIZE AS FLOAT ) * 100 /
                        CASE WHEN MAX_SIZE <= 0 THEN SIZE ELSE MAX_SIZE END, 2 )
            INTO :gv_ts_name, :gv_ts_pct
            FROM SYS.DATABASE_FILES
        ENDEXEC.
      ELSEIF gv_dbsys CS 'DB6' OR gv_dbsys CS 'DB2'.
        EXEC SQL PERFORMING f_ts_linha.
          SELECT TBSP_NAME, TBSP_UTILIZATION_PERCENT
            INTO :gv_ts_name, :gv_ts_pct
            FROM SYSIBMADM.TBSP_UTILIZATION
        ENDEXEC.
      ELSE.
        CONCATENATE 'Banco' gv_dbsys 'sem coleta implementada - usar DB02'
               INTO lv_txt SEPARATED BY space.
        PERFORM f_add USING '03' 'DB02' 'Verificar tablespaces / database'
                            c_mn '' 'Ocupacao maxima' 0 lv_txt.
        EXIT.
      ENDIF.
    CATCH cx_root INTO lx.
      gv_msg = lx->get_text( ).
      CONCATENATE 'Falha na leitura do banco:' gv_msg INTO lv_txt
             SEPARATED BY space.
      PERFORM f_add USING '03' 'DB02' 'Verificar tablespaces / database'
                          c_nv '' 'Ocupacao maxima' 0 lv_txt.
      EXIT.
  ENDTRY.

  IF gt_ts IS INITIAL.
    PERFORM f_add USING '03' 'DB02' 'Verificar tablespaces / database'
                        c_nv '' 'Ocupacao maxima' 0
                        'Consulta executada sem retorno - verificar autorizacao no banco'.
    EXIT.
  ENDIF.

  LOOP AT gt_ts INTO ls_ts.
    PERFORM f_det USING '03' ls_ts.
  ENDLOOP.

  IF gv_ts_max >= p_tsuso.
    lv_stat = c_al.
    IF gv_ts_max >= 97.
      lv_stat = c_cr.
    ENDIF.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  lv_apur = gv_ts_top.
  CONDENSE lv_apur.
  PERFORM f_pct_txt USING gv_ts_max CHANGING lv_txt.
  CONCATENATE 'Maior ocupacao:' lv_apur '=' lv_txt INTO lv_apur
         SEPARATED BY space.
  PERFORM f_num_txt USING p_tsuso '% de ocupacao' CHANGING lv_lim.

  PERFORM f_add USING '03' 'DB02' 'Verificar tablespaces / database'
                      lv_stat lv_apur lv_lim gv_ts_cnt
                      'Ocupacao dos tablespaces / arquivos de dados'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Rotina chamada pelo Native SQL (uma vez por linha) - item 03
*&---------------------------------------------------------------------*
FORM f_ts_linha.

  DATA: ls_ts  TYPE ty_c255,
        lv_pct TYPE c LENGTH 12.

  gv_ts_cnt = gv_ts_cnt + 1.
  WRITE gv_ts_pct TO lv_pct DECIMALS 2.
  CONDENSE lv_pct.
  CONCATENATE gv_ts_name '-' lv_pct '% ocupado' INTO ls_ts SEPARATED BY space.
  APPEND ls_ts TO gt_ts.

  IF gv_ts_pct > gv_ts_max.
    gv_ts_max = gv_ts_pct.
    gv_ts_top = gv_ts_name.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& 04 - SM50/SM66 : processos com tempo de execucao acima do limite
*&---------------------------------------------------------------------*
FORM f_chk_04_sm50.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_name TYPE string,
        lv_el   TYPE string,
        lv_sec  TYPE i,
        lv_cnt  TYPE i,
        lv_tot  TYPE i,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lr_wp   TYPE REF TO data,
        lv_wpok TYPE c LENGTH 1.

  FIELD-SYMBOLS: <lt_srv> TYPE STANDARD TABLE,
                 <ls_srv> TYPE any,
                 <lt_wp>  TYPE STANDARD TABLE,
                 <ls_wp>  TYPE any.

  PERFORM f_exec_item USING '04' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_srv_list.
  IF gv_srv_ok IS INITIAL.
    PERFORM f_add USING '04' 'SM50/SM66' 'Verificar processos longos'
                        c_nv '' 'Tempo maximo' 0
                        'Lista de servidores indisponivel'.
    EXIT.
  ENDIF.

  ASSIGN gt_srv->* TO <lt_srv>.

  LOOP AT <lt_srv> ASSIGNING <ls_srv>.
    PERFORM f_comp USING <ls_srv> 'NAME' CHANGING lv_name.
    CLEAR lv_wpok.
    PERFORM f_wp_list USING lv_name CHANGING lr_wp lv_wpok.
    CHECK lv_wpok = 'X'.
    ASSIGN lr_wp->* TO <lt_wp>.
    LOOP AT <lt_wp> ASSIGNING <ls_wp>.
      lv_tot = lv_tot + 1.
      PERFORM f_comp USING <ls_wp> 'WP_ELTIME' CHANGING lv_el.
      PERFORM f_num USING lv_el CHANGING lv_sec.
      IF lv_sec > p_wpsec.
        lv_cnt = lv_cnt + 1.
        CLEAR lv_txt.
        PERFORM f_wp_texto USING <ls_wp> lv_name lv_sec CHANGING lv_txt.
        PERFORM f_det USING '04' lv_txt.
      ENDIF.
    ENDLOOP.
  ENDLOOP.

  IF lv_tot = 0.
    PERFORM f_add USING '04' 'SM50/SM66' 'Verificar processos longos'
                        c_nv '' 'Tempo maximo' 0
                        'Nao foi possivel ler os work processes (TH_WPINFO)'.
    EXIT.
  ENDIF.

  IF lv_cnt > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' processo(s) acima do limite' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_tot ' processos analisados' CHANGING lv_aux.
  CONCATENATE lv_txt '(' lv_aux ')' INTO lv_txt SEPARATED BY space.
  PERFORM f_num_txt USING p_wpsec ' segundos' CHANGING lv_aux.

  PERFORM f_add USING '04' 'SM50/SM66' 'Verificar processos longos'
                      lv_stat lv_txt lv_aux lv_cnt
                      'Processos em execucao acima do tempo definido'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Monta o texto de detalhe de um work process (item 04)
*&---------------------------------------------------------------------*
FORM f_wp_texto USING is_wp TYPE any
                      iv_srv TYPE clike
                      iv_sec TYPE i
             CHANGING cv_txt TYPE string.

  DATA: lv_no   TYPE string,
        lv_typ  TYPE string,
        lv_user TYPE string,
        lv_rep  TYPE string,
        lv_act  TYPE string,
        lv_sec  TYPE string.

  PERFORM f_comp USING is_wp 'WP_NO'     CHANGING lv_no.
  PERFORM f_comp USING is_wp 'WP_TYP'    CHANGING lv_typ.
  PERFORM f_comp USING is_wp 'WP_IUSER'  CHANGING lv_user.
  IF lv_user IS INITIAL.
    PERFORM f_comp USING is_wp 'WP_USER' CHANGING lv_user.
  ENDIF.
  PERFORM f_comp USING is_wp 'WP_IREPORT' CHANGING lv_rep.
  IF lv_rep IS INITIAL.
    PERFORM f_comp USING is_wp 'WP_REPORT' CHANGING lv_rep.
  ENDIF.
  PERFORM f_comp USING is_wp 'WP_IACTION' CHANGING lv_act.
  IF lv_act IS INITIAL.
    PERFORM f_comp USING is_wp 'WP_ACTION' CHANGING lv_act.
  ENDIF.

  lv_sec = iv_sec.
  CONDENSE: lv_no, lv_typ, lv_user, lv_rep, lv_act, lv_sec.

  CONCATENATE iv_srv 'WP' lv_no lv_typ '/' lv_user '/' lv_rep '/'
              lv_act '/' lv_sec 's'
         INTO cv_txt SEPARATED BY space.

ENDFORM.

*&---------------------------------------------------------------------*
*& 05 - DB13 : jobs de banco de dados
*&---------------------------------------------------------------------*
FORM f_chk_05_db13.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_mask TYPE btcjob,
        lv_dat  TYPE d,
        lv_can  TYPE i,
        lv_fin  TYPE i,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2.

  TYPES: BEGIN OF ty_job,
           jobname  TYPE tbtco-jobname,
           status   TYPE tbtco-status,
           enddate  TYPE tbtco-enddate,
           endtime  TYPE tbtco-endtime,
         END OF ty_job.

  DATA: lt_job TYPE TABLE OF ty_job,
        ls_job TYPE ty_job,
        lv_dt  TYPE c LENGTH 10.

  PERFORM f_exec_item USING '05' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_mask = p_jobbkp.
  REPLACE ALL OCCURRENCES OF '*' IN lv_mask WITH '%'.
  IF lv_mask IS INITIAL.
    lv_mask = 'DBA:%'.
  ENDIF.

  lv_dat = sy-datum - p_jobdia.

  SELECT jobname status enddate endtime
    FROM tbtco INTO TABLE lt_job
   WHERE jobname LIKE lv_mask
     AND sdlstrtdt >= lv_dat.

  LOOP AT lt_job INTO ls_job.
    CASE ls_job-status.
      WHEN 'A'.
        lv_can = lv_can + 1.
        WRITE ls_job-enddate TO lv_dt DD/MM/YYYY.
        CONCATENATE 'CANCELADO:' ls_job-jobname 'em' lv_dt
               INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '05' lv_txt.
      WHEN 'F'.
        lv_fin = lv_fin + 1.
    ENDCASE.
  ENDLOOP.

  IF lv_can > 0.
    lv_stat = c_cr.
  ELSEIF lv_fin = 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_fin ' job(s) concluido(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_can ' cancelado(s)' CHANGING lv_aux.
  CONCATENATE lv_txt '/' lv_aux INTO lv_txt SEPARATED BY space.
  PERFORM f_num_txt USING p_jobdia ' dia(s) de janela' CHANGING lv_aux.

  PERFORM f_add USING '05' 'DB13' 'Jobs de banco de dados'
                      lv_stat lv_txt lv_aux lv_can
                      'Execucao dos jobs de banco (mascara informada)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 06 - SM21 : log do sistema (via SUBMIT com variante)
*&---------------------------------------------------------------------*
FORM f_chk_06_sm21.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_txt  TYPE TABLE OF ty_c255,
        ls_txt  TYPE ty_c255,
        lv_sub  TYPE c LENGTH 1,
        lv_cnt  TYPE i,
        lv_err  TYPE i,
        lv_up   TYPE ty_c255,
        lv_txt  TYPE string,
        lv_stat TYPE c LENGTH 2.

  PERFORM f_exec_item USING '06' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  IF p_var21 IS INITIAL.
    PERFORM f_add USING '06' 'SM21' 'Verificar log do sistema'
                        c_mn '' 'Sem erro critico' 0
                        'Informe a variante do programa RSLG0000 na tela de selecao para automatizar'.
    EXIT.
  ENDIF.

  PERFORM f_sub_variante USING p_prg21 p_var21 CHANGING lt_txt lv_sub.

  IF lv_sub IS INITIAL.
    PERFORM f_add USING '06' 'SM21' 'Verificar log do sistema'
                        c_nv '' 'Sem erro critico' 0
                        'Nao foi possivel executar o programa/variante informados'.
    EXIT.
  ENDIF.

  LOOP AT lt_txt INTO ls_txt.
    IF ls_txt IS INITIAL.
      CONTINUE.
    ENDIF.
    lv_cnt = lv_cnt + 1.
    lv_up = ls_txt.
    TRANSLATE lv_up TO UPPER CASE.
    IF lv_up CS 'ABEND'    OR lv_up CS 'ABORT'    OR
       lv_up CS 'ERRO'     OR lv_up CS 'ERROR'    OR
       lv_up CS 'DUMP'     OR lv_up CS 'ORA-'     OR
       lv_up CS 'DEADLOCK' OR lv_up CS 'SHUTDOWN' OR
       lv_up CS 'FALHA'.
      lv_err = lv_err + 1.
      IF lv_err <= p_maxdet.
        PERFORM f_det USING '06' ls_txt.
      ENDIF.
    ENDIF.
  ENDLOOP.

  IF lv_err > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' linha(s) com indicio de erro' CHANGING lv_txt.
  PERFORM f_add USING '06' 'SM21' 'Verificar log do sistema'
                      lv_stat lv_txt 'Sem erro critico' lv_err
                      'Analise por palavras-chave sobre a saida do RSLG0000'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 07 - SM12 : locks antigos
*&---------------------------------------------------------------------*
FORM f_chk_07_sm12.

  DATA: lv_ok    TYPE c LENGTH 1,
        lt_par   TYPE abap_func_parmbind_tab,
        lr_enq   TYPE REF TO data,
        lr_cli   TYPE REF TO data,
        lv_subrc TYPE sy-subrc,
        lv_tab   TYPE c LENGTH 30,
        lv_cnt   TYPE i,
        lv_old   TYPE i,
        lv_min   TYPE i,
        lv_dat   TYPE d,
        lv_tim   TYPE t,
        lv_sdat  TYPE string,
        lv_stim  TYPE string,
        lv_usr   TYPE string,
        lv_gname TYPE string,
        lv_garg  TYPE string,
        lv_txt   TYPE string,
        lv_aux   TYPE string,
        lv_stat  TYPE c LENGTH 2,
        lv_dok   TYPE c LENGTH 1.

  FIELD-SYMBOLS: <lt_enq> TYPE STANDARD TABLE,
                 <ls_enq> TYPE any,
                 <lv_cli> TYPE any.

  PERFORM f_exec_item USING '07' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_tab = 'SEQG3'.
  PERFORM f_create_tab USING lv_tab CHANGING lr_enq lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '07' 'SM12' 'Verificar locks antigos'
                        c_nv '' 'Idade maxima' 0
                        'Estrutura SEQG3 indisponivel no release'.
    EXIT.
  ENDIF.

  CREATE DATA lr_cli TYPE c LENGTH 3.
  ASSIGN lr_cli->* TO <lv_cli>.
  <lv_cli> = space.

  PERFORM f_par USING abap_func_exporting 'GCLIENT' lr_cli CHANGING lt_par.
  PERFORM f_par USING abap_func_tables    'ENQ'     lr_enq CHANGING lt_par.
  PERFORM f_fm_call USING 'ENQUEUE_READ' CHANGING lt_par lv_subrc.

  IF lv_subrc <> 0.
    PERFORM f_add USING '07' 'SM12' 'Verificar locks antigos'
                        c_nv '' 'Idade maxima' 0
                        'Falha na leitura dos bloqueios (ENQUEUE_READ)'.
    EXIT.
  ENDIF.

  ASSIGN lr_enq->* TO <lt_enq>.

  LOOP AT <lt_enq> ASSIGNING <ls_enq>.
    lv_cnt = lv_cnt + 1.
    PERFORM f_comp USING <ls_enq> 'GTDATE' CHANGING lv_sdat.
    PERFORM f_comp USING <ls_enq> 'GTTIME' CHANGING lv_stim.
    CLEAR: lv_dat, lv_tim.
    lv_dat = lv_sdat.
    lv_tim = lv_stim.
    IF lv_dat IS INITIAL.
      CONTINUE.
    ENDIF.
    PERFORM f_diff_min USING lv_dat lv_tim CHANGING lv_min.
    IF lv_min > p_lckmin.
      lv_old = lv_old + 1.
      IF lv_old <= p_maxdet.
        PERFORM f_comp USING <ls_enq> 'GUNAME' CHANGING lv_usr.
        PERFORM f_comp USING <ls_enq> 'GNAME'  CHANGING lv_gname.
        PERFORM f_comp USING <ls_enq> 'GARG'   CHANGING lv_garg.
        lv_aux = lv_min.
        CONDENSE: lv_usr, lv_gname, lv_garg, lv_aux.
        CONCATENATE 'Usuario' lv_usr '/ objeto' lv_gname '/ arg' lv_garg
                    '/ ha' lv_aux 'min'
               INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '07' lv_txt.
      ENDIF.
    ENDIF.
  ENDLOOP.

  IF lv_old > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_old ' lock(s) antigo(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_cnt ' lock(s) no total' CHANGING lv_aux.
  CONCATENATE lv_txt 'de' lv_aux INTO lv_txt SEPARATED BY space.
  PERFORM f_num_txt USING p_lckmin ' minutos' CHANGING lv_aux.

  PERFORM f_add USING '07' 'SM12' 'Verificar locks antigos'
                      lv_stat lv_txt lv_aux lv_old
                      'Bloqueios ativos ha mais tempo que o limite'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 08 - SM13 : updates nao concluidos
*&---------------------------------------------------------------------*
FORM f_chk_08_sm13.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_cnt  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lr_tab  TYPE REF TO data,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_usr  TYPE string,
        lv_rep  TYPE string,
        lv_dat  TYPE string,
        lv_n    TYPE i.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '08' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dyn_count USING 'VBHDR' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '08' 'SM13' 'Verificar updates nao concluidos'
                        c_nv '' 'Qtde maxima' 0
                        'Tabela VBHDR indisponivel'.
    EXIT.
  ENDIF.

  IF lv_cnt > 0.
    PERFORM f_dyn_read USING 'VBHDR' lt_w p_maxdet CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        lv_n = lv_n + 1.
        PERFORM f_comp USING <ls_tab> 'VBUSR'    CHANGING lv_usr.
        PERFORM f_comp USING <ls_tab> 'VBREPORT' CHANGING lv_rep.
        PERFORM f_comp USING <ls_tab> 'VBDATE'   CHANGING lv_dat.
        CONDENSE: lv_usr, lv_rep, lv_dat.
        CONCATENATE 'Usuario' lv_usr '/ programa' lv_rep '/ em' lv_dat
               INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '08' lv_txt.
      ENDLOOP.
    ENDIF.
  ENDIF.

  IF lv_cnt > p_updqtd.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' update(s) pendente(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING p_updqtd ' registro(s)' CHANGING lv_aux.

  PERFORM f_add USING '08' 'SM13' 'Verificar updates nao concluidos'
                      lv_stat lv_txt lv_aux lv_cnt
                      'Registros de atualizacao pendentes no mandante'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 09 - SM37 : jobs cancelados
*&---------------------------------------------------------------------*
FORM f_chk_09_sm37.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_dat  TYPE d,
        lv_cnt  TYPE i,
        lv_n    TYPE i,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_dt   TYPE c LENGTH 10,
        lv_hr   TYPE c LENGTH 8,
        lv_stat TYPE c LENGTH 2.

  TYPES: BEGIN OF ty_job,
           jobname  TYPE tbtco-jobname,
           sdluname TYPE tbtco-sdluname,
           enddate  TYPE tbtco-enddate,
           endtime  TYPE tbtco-endtime,
         END OF ty_job.

  DATA: lt_job TYPE TABLE OF ty_job,
        ls_job TYPE ty_job.

  PERFORM f_exec_item USING '09' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_dat = sy-datum - p_jobdia.

  SELECT jobname sdluname enddate endtime
    FROM tbtco INTO TABLE lt_job
   WHERE status = 'A'
     AND sdlstrtdt >= lv_dat.

  DESCRIBE TABLE lt_job LINES lv_cnt.

  SORT lt_job BY enddate DESCENDING endtime DESCENDING.

  LOOP AT lt_job INTO ls_job.
    lv_n = lv_n + 1.
    IF lv_n > p_maxdet.
      EXIT.
    ENDIF.
    WRITE ls_job-enddate TO lv_dt DD/MM/YYYY.
    WRITE ls_job-endtime TO lv_hr USING EDIT MASK '__:__:__'.
    CONCATENATE ls_job-jobname '/ usuario' ls_job-sdluname
                '/ fim' lv_dt lv_hr
           INTO lv_txt SEPARATED BY space.
    PERFORM f_det USING '09' lv_txt.
  ENDLOOP.

  IF lv_cnt > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' job(s) cancelado(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING p_jobdia ' dia(s) de janela' CHANGING lv_aux.

  PERFORM f_add USING '09' 'SM37' 'Verificar jobs cancelados'
                      lv_stat lv_txt lv_aux lv_cnt
                      'Jobs com status cancelado na janela analisada'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 10 - ST22 : dumps
*&---------------------------------------------------------------------*
FORM f_chk_10_st22.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_cnt  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_dat  TYPE d,
        lv_dats TYPE c LENGTH 8,
        lv_w    TYPE string,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_uzt  TYPE string,
        lv_unm  TYPE string,
        lv_dt   TYPE string,
        lv_hst  TYPE string.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '10' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_dat  = sy-datum - p_jobdia.
  lv_dats = lv_dat.

  CONCATENATE 'DATUM >= ''' lv_dats '''' INTO lv_w.
  PERFORM f_w USING lv_w CHANGING lt_w.
  PERFORM f_w USING 'AND SEQNO = ''000''' CHANGING lt_w.

  PERFORM f_dyn_count USING 'SNAP' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '10' 'ST22' 'Verificar dumps'
                        c_nv '' 'Qtde maxima' 0
                        'Tabela SNAP indisponivel'.
    EXIT.
  ENDIF.

  IF lv_cnt > 0.
    PERFORM f_dyn_read USING 'SNAP' lt_w p_maxdet CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        PERFORM f_comp USING <ls_tab> 'DATUM' CHANGING lv_dt.
        PERFORM f_comp USING <ls_tab> 'UZEIT' CHANGING lv_uzt.
        PERFORM f_comp USING <ls_tab> 'UNAME' CHANGING lv_unm.
        PERFORM f_comp USING <ls_tab> 'AHOST' CHANGING lv_hst.
        CONDENSE: lv_dt, lv_uzt, lv_unm, lv_hst.
        CONCATENATE lv_dt lv_uzt '/ usuario' lv_unm '/ host' lv_hst
               INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '10' lv_txt.
      ENDLOOP.
    ENDIF.
  ENDIF.

  IF lv_cnt > p_dmpqtd.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' dump(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING p_dmpqtd ' dump(s)' CHANGING lv_aux.

  PERFORM f_add USING '10' 'ST22' 'Verificar dumps'
                      lv_stat lv_txt lv_aux lv_cnt
                      'Dumps registrados na janela analisada'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 11 - SP01 : spool de impressao
*&---------------------------------------------------------------------*
FORM f_chk_11_sp01.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_cnt  TYPE i,
        lv_err  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_val  TYPE string,
        lv_up   TYPE string,
        lv_id   TYPE string,
        lv_own  TYPE string.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '11' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dyn_count USING 'TSP01' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '11' 'SP01' 'Verificar spool de impressao'
                        c_nv '' 'Sem erro no spool' 0
                        'Tabela TSP01 indisponivel'.
    EXIT.
  ENDIF.

  " Status das requisicoes de saida (campo varia por release)
  PERFORM f_dd_fld_existe USING 'TSP01' 'RQSTATUS' CHANGING lv_fok.

  IF lv_fok = 'X'.
    PERFORM f_dyn_read USING 'TSP01' lt_w 2000 CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        PERFORM f_comp USING <ls_tab> 'RQSTATUS' CHANGING lv_val.
        lv_up = lv_val.
        TRANSLATE lv_up TO UPPER CASE.
        IF lv_up CS 'ERR' OR lv_up CS 'PROBL' OR lv_up CS 'FEHL'.
          lv_err = lv_err + 1.
          IF lv_err <= p_maxdet.
            PERFORM f_comp USING <ls_tab> 'RQIDENT' CHANGING lv_id.
            PERFORM f_comp USING <ls_tab> 'RQOWNER' CHANGING lv_own.
            CONDENSE: lv_id, lv_own, lv_val.
            CONCATENATE 'Spool' lv_id '/ usuario' lv_own '/ status' lv_val
                   INTO lv_txt SEPARATED BY space.
            PERFORM f_det USING '11' lv_txt.
          ENDIF.
        ENDIF.
      ENDLOOP.
    ENDIF.
    IF lv_err > 0.
      lv_stat = c_al.
    ELSE.
      lv_stat = c_ok.
    ENDIF.
  ELSE.
    lv_stat = c_mn.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' requisicao(oes) com erro' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_cnt ' no spool' CHANGING lv_aux.
  CONCATENATE lv_txt 'de' lv_aux INTO lv_txt SEPARATED BY space.

  IF lv_stat = c_mn.
    PERFORM f_add USING '11' 'SP01' 'Verificar spool de impressao'
                        c_mn lv_aux 'Sem erro no spool' lv_cnt
                        'Campo de status nao localizado no release - conferir na SP01'.
  ELSE.
    PERFORM f_add USING '11' 'SP01' 'Verificar spool de impressao'
                        lv_stat lv_txt 'Sem erro no spool' lv_err
                        'Requisicoes de spool com indicacao de erro'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& 12 - STMS : filas de importacao
*&---------------------------------------------------------------------*
FORM f_chk_12_stms.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_w    TYPE string,
        lv_cnt  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_rc   TYPE string,
        lv_num  TYPE i,
        lv_trk  TYPE string,
        lv_err  TYPE i.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '12' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dd_fld_existe USING 'TMSBUFFER' 'SYSNAM' CHANGING lv_fok.
  IF lv_fok = 'X'.
    CONCATENATE 'SYSNAM = ''' sy-sysid '''' INTO lv_w.
    PERFORM f_w USING lv_w CHANGING lt_w.
  ENDIF.

  PERFORM f_dyn_count USING 'TMSBUFFER' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '12' 'STMS' 'Verificar filas de importacao'
                        c_nv '' 'Sem request com erro' 0
                        'Tabela TMSBUFFER indisponivel - conferir na STMS'.
    EXIT.
  ENDIF.

  PERFORM f_dd_fld_existe USING 'TMSBUFFER' 'RETCODE' CHANGING lv_fok.

  IF lv_fok = 'X' AND lv_cnt > 0.
    PERFORM f_dyn_read USING 'TMSBUFFER' lt_w 2000 CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        PERFORM f_comp USING <ls_tab> 'RETCODE' CHANGING lv_rc.
        PERFORM f_num USING lv_rc CHANGING lv_num.
        IF lv_num >= 8.
          lv_err = lv_err + 1.
          IF lv_err <= p_maxdet.
            PERFORM f_comp USING <ls_tab> 'TRKORR' CHANGING lv_trk.
            CONDENSE: lv_trk, lv_rc.
            CONCATENATE 'Request' lv_trk '/ RC' lv_rc
                   INTO lv_txt SEPARATED BY space.
            PERFORM f_det USING '12' lv_txt.
          ENDIF.
        ENDIF.
      ENDLOOP.
    ENDIF.
  ENDIF.

  IF lv_err > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' request(s) na fila' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_err ' com RC >= 8' CHANGING lv_aux.
  CONCATENATE lv_txt '/' lv_aux INTO lv_txt SEPARATED BY space.

  PERFORM f_add USING '12' 'STMS' 'Verificar filas de importacao'
                      lv_stat lv_txt 'Sem request com RC >= 8' lv_err
                      'Consistencia da fila de importacao do sistema'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 13 - SM58 : erros de tRFC
*&---------------------------------------------------------------------*
FORM f_chk_13_sm58.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_cnt  TYPE i,
        lv_err  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_sta  TYPE string,
        lv_dst  TYPE string,
        lv_up   TYPE string.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '13' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dyn_count USING 'ARFCSSTATE' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '13' 'SM58' 'Verificar erros de RFC'
                        c_nv '' 'Sem LUW em erro' 0
                        'Tabela ARFCSSTATE indisponivel'.
    EXIT.
  ENDIF.

  PERFORM f_dd_fld_existe USING 'ARFCSSTATE' 'ARFCSTATE' CHANGING lv_fok.

  IF lv_fok = 'X' AND lv_cnt > 0.
    PERFORM f_dyn_read USING 'ARFCSSTATE' lt_w 2000 CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        PERFORM f_comp USING <ls_tab> 'ARFCSTATE' CHANGING lv_sta.
        lv_up = lv_sta.
        TRANSLATE lv_up TO UPPER CASE.
        IF lv_up CS 'FAIL' OR lv_up CS 'ERR' OR lv_up CS 'ABORT'.
          lv_err = lv_err + 1.
          IF lv_err <= p_maxdet.
            PERFORM f_comp USING <ls_tab> 'ARFCDEST' CHANGING lv_dst.
            CONDENSE: lv_sta, lv_dst.
            CONCATENATE 'Destino' lv_dst '/ status' lv_sta
                   INTO lv_txt SEPARATED BY space.
            PERFORM f_det USING '13' lv_txt.
          ENDIF.
        ENDIF.
      ENDLOOP.
    ENDIF.
  ENDIF.

  IF lv_err > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' LUW(s) com erro' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_cnt ' LUW(s) pendente(s)' CHANGING lv_aux.
  CONCATENATE lv_txt 'de' lv_aux INTO lv_txt SEPARATED BY space.

  PERFORM f_add USING '13' 'SM58' 'Verificar erros de RFC'
                      lv_stat lv_txt 'Sem LUW em erro' lv_err
                      'Chamadas tRFC pendentes/com erro'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 14 - SMQ1 : filas de saida qRFC
*&---------------------------------------------------------------------*
FORM f_chk_14_smq1.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '14' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_qrfc USING '14' 'SMQ1' 'TRFCQOUT'
                       'Verificar filas de saida (qRFC)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 15 - SMQ2 : filas de entrada qRFC
*&---------------------------------------------------------------------*
FORM f_chk_15_smq2.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '15' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_qrfc USING '15' 'SMQ2' 'TRFCQIN'
                       'Verificar filas de entrada (qRFC)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Rotina comum das filas qRFC (itens 14 e 15)
*&---------------------------------------------------------------------*
FORM f_qrfc USING iv_item  TYPE clike
                  iv_tcode TYPE clike
                  iv_tab   TYPE clike
                  iv_desc  TYPE clike.

  DATA: lt_w    TYPE tt_where,
        lv_cnt  TYPE i,
        lv_err  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_sta  TYPE string,
        lv_up   TYPE string,
        lv_qn   TYPE string,
        lv_tab  TYPE c LENGTH 30.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  lv_tab = iv_tab.

  PERFORM f_dyn_count USING lv_tab lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    CONCATENATE 'Tabela' lv_tab 'indisponivel' INTO lv_txt SEPARATED BY space.
    PERFORM f_add USING iv_item iv_tcode iv_desc
                        c_nv '' 'Sem fila em erro' 0 lv_txt.
    EXIT.
  ENDIF.

  PERFORM f_dd_fld_existe USING lv_tab 'QSTATE' CHANGING lv_fok.

  IF lv_fok = 'X' AND lv_cnt > 0.
    PERFORM f_dyn_read USING lv_tab lt_w 2000 CHANGING lr_tab lv_dok.
    IF lv_dok = 'X'.
      ASSIGN lr_tab->* TO <lt_tab>.
      LOOP AT <lt_tab> ASSIGNING <ls_tab>.
        PERFORM f_comp USING <ls_tab> 'QSTATE' CHANGING lv_sta.
        lv_up = lv_sta.
        TRANSLATE lv_up TO UPPER CASE.
        IF lv_up <> 'READY' AND lv_up <> 'RUNNING' AND lv_up IS NOT INITIAL.
          lv_err = lv_err + 1.
          IF lv_err <= p_maxdet.
            PERFORM f_comp USING <ls_tab> 'QNAME' CHANGING lv_qn.
            CONDENSE: lv_qn, lv_sta.
            CONCATENATE 'Fila' lv_qn '/ status' lv_sta
                   INTO lv_txt SEPARATED BY space.
            PERFORM f_det USING iv_item lv_txt.
          ENDIF.
        ENDIF.
      ENDLOOP.
    ENDIF.
  ENDIF.

  IF lv_err > p_qrfcqt.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' fila(s) em erro' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_cnt ' entrada(s) na fila' CHANGING lv_aux.
  CONCATENATE lv_txt '/' lv_aux INTO lv_txt SEPARATED BY space.

  PERFORM f_add USING iv_item iv_tcode iv_desc
                      lv_stat lv_txt 'Sem fila em erro' lv_err
                      'Entradas qRFC em status diferente de READY/RUNNING'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 16 - ST06 : area livre nos discos (via comando externo SM49)
*&---------------------------------------------------------------------*
FORM f_chk_16_st06.

  DATA: lv_ok    TYPE c LENGTH 1,
        lt_par   TYPE abap_func_parmbind_tab,
        lr_cmd   TYPE REF TO data,
        lr_add   TYPE REF TO data,
        lr_prot  TYPE REF TO data,
        lv_subrc TYPE sy-subrc,
        lv_dok   TYPE c LENGTH 1,
        lv_line  TYPE string,
        lv_pct   TYPE i,
        lv_max   TYPE i,
        lv_txt   TYPE string,
        lv_aux   TYPE string,
        lv_stat  TYPE c LENGTH 2,
        lv_n     TYPE i.

  FIELD-SYMBOLS: <lv_cmd>  TYPE any,
                 <lv_add>  TYPE any,
                 <lt_prot> TYPE STANDARD TABLE,
                 <ls_prot> TYPE any.

  PERFORM f_exec_item USING '16' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  IF p_cmddf IS INITIAL.
    PERFORM f_add USING '16' 'ST06' 'Verificar area livre nos discos'
                        c_mn '' 'Espaco livre minimo' 0
                        'Informe o comando externo (SM49) na tela de selecao para automatizar'.
    EXIT.
  ENDIF.

  PERFORM f_create_tab USING 'BTCXPM' CHANGING lr_prot lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '16' 'ST06' 'Verificar area livre nos discos'
                        c_nv '' 'Espaco livre minimo' 0
                        'Estrutura BTCXPM indisponivel'.
    EXIT.
  ENDIF.

  CREATE DATA lr_cmd TYPE c LENGTH 30.
  ASSIGN lr_cmd->* TO <lv_cmd>.
  <lv_cmd> = p_cmddf.

  CREATE DATA lr_add TYPE c LENGTH 60.
  ASSIGN lr_add->* TO <lv_add>.
  <lv_add> = p_cmdpar.

  PERFORM f_par USING abap_func_exporting 'COMMANDNAME'           lr_cmd  CHANGING lt_par.
  PERFORM f_par USING abap_func_exporting 'ADDITIONAL_PARAMETERS' lr_add  CHANGING lt_par.
  PERFORM f_par USING abap_func_tables    'EXEC_PROTOCOL'         lr_prot CHANGING lt_par.
  PERFORM f_fm_call USING 'SXPG_COMMAND_EXECUTE' CHANGING lt_par lv_subrc.

  IF lv_subrc <> 0.
    PERFORM f_add USING '16' 'ST06' 'Verificar area livre nos discos'
                        c_nv '' 'Espaco livre minimo' 0
                        'Falha ao executar o comando externo (SXPG_COMMAND_EXECUTE)'.
    EXIT.
  ENDIF.

  ASSIGN lr_prot->* TO <lt_prot>.

  LOOP AT <lt_prot> ASSIGNING <ls_prot>.
    PERFORM f_comp USING <ls_prot> 'MESSAGE' CHANGING lv_line.
    IF lv_line IS INITIAL.
      CONTINUE.
    ENDIF.
    lv_n = lv_n + 1.
    IF lv_n <= p_maxdet.
      PERFORM f_det USING '16' lv_line.
    ENDIF.
    PERFORM f_pct_extrai USING lv_line CHANGING lv_pct.
    IF lv_pct > lv_max.
      lv_max = lv_pct.
    ENDIF.
  ENDLOOP.

  IF lv_max = 0.
    PERFORM f_add USING '16' 'ST06' 'Verificar area livre nos discos'
                        c_mn '' 'Espaco livre minimo' 0
                        'Saida do comando sem percentual identificavel - conferir na ST06'.
    EXIT.
  ENDIF.

  IF ( 100 - lv_max ) < p_dsklre.
    lv_stat = c_al.
    IF ( 100 - lv_max ) < 3.
      lv_stat = c_cr.
    ENDIF.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_max '% de uso no filesystem mais cheio' CHANGING lv_txt.
  PERFORM f_num_txt USING p_dsklre '% livre no minimo' CHANGING lv_aux.

  PERFORM f_add USING '16' 'ST06' 'Verificar area livre nos discos'
                      lv_stat lv_txt lv_aux lv_max
                      'Ocupacao dos filesystems retornada pelo comando externo'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 17 - SCC4 : mandante aberto/fechado
*&---------------------------------------------------------------------*
FORM f_chk_17_scc4.

  DATA: lv_ok    TYPE c LENGTH 1,
        lv_bad   TYPE i,
        lv_txt   TYPE string,
        lv_stat  TYPE c LENGTH 2,
        lv_usr   TYPE string,
        lv_dat   TYPE string,
        lv_where TYPE string,
        lt_w     TYPE tt_where,
        lr_tab   TYPE REF TO data,
        lv_dok   TYPE c LENGTH 1.

  TYPES: BEGIN OF ty_t000,
           mandt      TYPE t000-mandt,
           mtext      TYPE t000-mtext,
           cccategory TYPE t000-cccategory,
           cccoractiv TYPE t000-cccoractiv,
           ccnocliind TYPE t000-ccnocliind,
         END OF ty_t000.

  DATA: lt_t000 TYPE TABLE OF ty_t000,
        ls_t000 TYPE ty_t000.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '17' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  SELECT mandt mtext cccategory cccoractiv ccnocliind
    FROM t000 INTO TABLE lt_t000.

  IF sy-subrc <> 0.
    PERFORM f_add USING '17' 'SCC4' 'Verificar mandante'
                        c_nv '' 'Fechado em PRD/QAS' 0
                        'Nao foi possivel ler a T000'.
    EXIT.
  ENDIF.

  LOOP AT lt_t000 INTO ls_t000.
    " Somente mandantes produtivos/qualidade sao criticos
    IF ls_t000-cccategory <> 'P' AND ls_t000-cccategory <> 'T' AND
       ls_t000-mandt <> sy-mandt.
      CONTINUE.
    ENDIF.

    IF ls_t000-cccoractiv = '2' AND ls_t000-ccnocliind = '3'.
      CONCATENATE 'Mandante' ls_t000-mandt ls_t000-mtext '- fechado (OK)'
             INTO lv_txt SEPARATED BY space.
      PERFORM f_det USING '17' lv_txt.
    ELSE.
      lv_bad = lv_bad + 1.
      CLEAR: lv_usr, lv_dat.
      CLEAR lt_w.
      CONCATENATE 'MANDT = ''' ls_t000-mandt '''' INTO lv_where.
      PERFORM f_w USING lv_where CHANGING lt_w.
      PERFORM f_dyn_read USING 'T000' lt_w 1 CHANGING lr_tab lv_dok.
      IF lv_dok = 'X'.
        ASSIGN lr_tab->* TO <lt_tab>.
        LOOP AT <lt_tab> ASSIGNING <ls_tab>.
          PERFORM f_comp USING <ls_tab> 'CHANGEUSER' CHANGING lv_usr.
          PERFORM f_comp USING <ls_tab> 'CHANGEDATE' CHANGING lv_dat.
        ENDLOOP.
      ENDIF.
      CONDENSE: lv_usr, lv_dat.
      CONCATENATE 'ABERTO: mandante' ls_t000-mandt ls_t000-mtext
                  '/ modificado por' lv_usr 'em' lv_dat
             INTO lv_txt SEPARATED BY space.
      PERFORM f_det USING '17' lv_txt.
    ENDIF.
  ENDLOOP.

  IF lv_bad > 0.
    lv_stat = c_cr.
    PERFORM f_num_txt USING lv_bad ' mandante(s) aberto(s)' CHANGING lv_txt.
  ELSE.
    lv_stat = c_ok.
    lv_txt = 'Mandantes produtivos fechados'.
  ENDIF.

  PERFORM f_add USING '17' 'SCC4' 'Verificar mandante'
                      lv_stat lv_txt 'Sem modificacoes permitidas' lv_bad
                      'Opcoes de modificacao do mandante (CCCORACTIV/CCNOCLIIND)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 18 - SM04 : usuarios logados e sessoes
*&---------------------------------------------------------------------*
FORM f_chk_18_sm04.

  DATA: lv_ok    TYPE c LENGTH 1,
        lt_par   TYPE abap_func_parmbind_tab,
        lr_usr   TYPE REF TO data,
        lv_subrc TYPE sy-subrc,
        lv_dok   TYPE c LENGTH 1,
        lv_ses   TYPE i,
        lv_txt   TYPE string,
        lv_aux   TYPE string,
        lv_stat  TYPE c LENGTH 2,
        lv_bname TYPE string,
        lv_type  TYPE c LENGTH 10,
        lt_usr   TYPE TABLE OF string,
        lv_qtd   TYPE i.

  FIELD-SYMBOLS: <lt_usr> TYPE STANDARD TABLE,
                 <ls_usr> TYPE any.

  PERFORM f_exec_item USING '18' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_type = 'UINFO'.
  PERFORM f_create_tab USING lv_type CHANGING lr_usr lv_dok.
  IF lv_dok IS INITIAL.
    lv_type = 'UINFO2'.
    PERFORM f_create_tab USING lv_type CHANGING lr_usr lv_dok.
  ENDIF.

  IF lv_dok IS INITIAL.
    PERFORM f_add USING '18' 'SM04' 'Usuarios logados / sessoes'
                        c_nv '' 'Sessoes maximas' 0
                        'Estrutura UINFO/UINFO2 indisponivel'.
    EXIT.
  ENDIF.

  PERFORM f_par USING abap_func_tables 'USR_TABL' lr_usr CHANGING lt_par.
  PERFORM f_fm_call USING 'TH_USER_LIST' CHANGING lt_par lv_subrc.

  IF lv_subrc <> 0.
    PERFORM f_add USING '18' 'SM04' 'Usuarios logados / sessoes'
                        c_nv '' 'Sessoes maximas' 0
                        'Falha na leitura das sessoes (TH_USER_LIST)'.
    EXIT.
  ENDIF.

  ASSIGN lr_usr->* TO <lt_usr>.

  LOOP AT <lt_usr> ASSIGNING <ls_usr>.
    lv_ses = lv_ses + 1.
    PERFORM f_comp USING <ls_usr> 'BNAME' CHANGING lv_bname.
    CONDENSE lv_bname.
    IF lv_bname IS NOT INITIAL.
      READ TABLE lt_usr TRANSPORTING NO FIELDS
           WITH KEY table_line = lv_bname.
      IF sy-subrc <> 0.
        APPEND lv_bname TO lt_usr.
      ENDIF.
    ENDIF.
  ENDLOOP.

  DESCRIBE TABLE lt_usr LINES lv_qtd.

  IF lv_ses > p_sesmax.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_qtd ' usuario(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_ses ' sessao(oes)' CHANGING lv_aux.
  CONCATENATE lv_txt 'em' lv_aux INTO lv_txt SEPARATED BY space.
  PERFORM f_num_txt USING p_sesmax ' sessoes' CHANGING lv_aux.

  PERFORM f_add USING '18' 'SM04' 'Usuarios logados / sessoes'
                      lv_stat lv_txt lv_aux lv_ses
                      'Sessoes abertas no sistema'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 19 - AL12 : buffers (verificacao manual)
*&---------------------------------------------------------------------*
FORM f_chk_19_al12.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '19' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '19' 'AL12' 'Exibicao das tabelas de buffer'
                      c_mn '' 'Hit ratio >= 98%' 0
                      'Verificar manualmente o % de hits dos buffers na AL12'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 20 - SICF : servicos HTTP (verificacao manual)
*&---------------------------------------------------------------------*
FORM f_chk_20_sicf.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '20' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '20' 'SICF' 'Ativacao de servicos HTTP'
                      c_mn '' 'Servicos ativos' 0
                      'Verificar manualmente os servicos de comunicacao HTTP na SICF'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 21 - SLG1 : logs de aplicacao com erro
*&---------------------------------------------------------------------*
FORM f_chk_21_slg1.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_w    TYPE string,
        lv_dat  TYPE d,
        lv_dats TYPE c LENGTH 8,
        lv_dok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_err  TYPE i,
        lv_tot  TYPE i,
        lv_cnta TYPE string,
        lv_cnte TYPE string,
        lv_na   TYPE i,
        lv_ne   TYPE i,
        lv_obj  TYPE string,
        lv_sub  TYPE string,
        lv_ext  TYPE string,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '21' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  lv_dat  = sy-datum - p_jobdia.
  lv_dats = lv_dat.
  CONCATENATE 'ALDATE >= ''' lv_dats '''' INTO lv_w.
  PERFORM f_w USING lv_w CHANGING lt_w.

  PERFORM f_dyn_read USING 'BALHDR' lt_w 5000 CHANGING lr_tab lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '21' 'SLG1' 'Logs de aplicacao com erro'
                        c_nv '' 'Sem log com erro' 0
                        'Tabela BALHDR indisponivel'.
    EXIT.
  ENDIF.

  ASSIGN lr_tab->* TO <lt_tab>.

  LOOP AT <lt_tab> ASSIGNING <ls_tab>.
    lv_tot = lv_tot + 1.
    PERFORM f_comp USING <ls_tab> 'MSG_CNT_A' CHANGING lv_cnta.
    PERFORM f_comp USING <ls_tab> 'MSG_CNT_E' CHANGING lv_cnte.
    PERFORM f_num USING lv_cnta CHANGING lv_na.
    PERFORM f_num USING lv_cnte CHANGING lv_ne.
    IF lv_na > 0 OR lv_ne > 0.
      lv_err = lv_err + 1.
      IF lv_err <= p_maxdet.
        PERFORM f_comp USING <ls_tab> 'OBJECT'    CHANGING lv_obj.
        PERFORM f_comp USING <ls_tab> 'SUBOBJECT' CHANGING lv_sub.
        PERFORM f_comp USING <ls_tab> 'EXTNUMBER' CHANGING lv_ext.
        CONDENSE: lv_obj, lv_sub, lv_ext.
        CONCATENATE 'Objeto' lv_obj '/' lv_sub '/' lv_ext
               INTO lv_txt SEPARATED BY space.
        PERFORM f_det USING '21' lv_txt.
      ENDIF.
    ENDIF.
  ENDLOOP.

  IF lv_err > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' log(s) com erro/abort' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_tot ' log(s) analisado(s)' CHANGING lv_aux.
  CONCATENATE lv_txt 'de' lv_aux INTO lv_txt SEPARATED BY space.

  PERFORM f_add USING '21' 'SLG1' 'Logs de aplicacao com erro'
                      lv_stat lv_txt 'Sem log com erro' lv_err
                      'Logs de aplicacao com mensagens de erro ou abort'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 22 - SLG2 : logs de aplicacao expirados
*&---------------------------------------------------------------------*
FORM f_chk_22_slg2.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_w    TYPE string,
        lv_hoje TYPE c LENGTH 8,
        lv_cnt  TYPE i,
        lv_dok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2.

  PERFORM f_exec_item USING '22' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dd_fld_existe USING 'BALHDR' 'ALDATE_DEL' CHANGING lv_fok.
  IF lv_fok IS INITIAL.
    PERFORM f_add USING '22' 'SLG2' 'Logs de aplicacao expirados'
                        c_nv '' 'Qtde maxima' 0
                        'Campo ALDATE_DEL nao existe no release - conferir na SLG2'.
    EXIT.
  ENDIF.

  lv_hoje = sy-datum.
  CONCATENATE 'ALDATE_DEL < ''' lv_hoje '''' INTO lv_w.
  PERFORM f_w USING lv_w CHANGING lt_w.
  PERFORM f_w USING 'AND ALDATE_DEL <> ''00000000''' CHANGING lt_w.

  PERFORM f_dyn_count USING 'BALHDR' lt_w CHANGING lv_cnt lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '22' 'SLG2' 'Logs de aplicacao expirados'
                        c_nv '' 'Qtde maxima' 0
                        'Falha na leitura da BALHDR'.
    EXIT.
  ENDIF.

  IF lv_cnt > p_slgexp.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' log(s) expirado(s)' CHANGING lv_txt.
  PERFORM f_num_txt USING p_slgexp ' log(s)' CHANGING lv_aux.
  PERFORM f_det USING '22' lv_txt.

  PERFORM f_add USING '22' 'SLG2' 'Logs de aplicacao expirados'
                      lv_stat lv_txt lv_aux lv_cnt
                      'Logs com data de expiracao vencida (eliminar na SLG2)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 23 - SM56 : buffer de intervalo de numeracao (manual)
*&---------------------------------------------------------------------*
FORM f_chk_23_sm56.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '23' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '23' 'SM56' 'Buffer de intervalo de numeracao'
                      c_mn '' 'Sem inconsistencia' 0
                      'Verificar manualmente o buffer de numeracao na SM56'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 24 - SMICM : monitor ICM (manual)
*&---------------------------------------------------------------------*
FORM f_chk_24_smicm.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '24' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '24' 'SMICM' 'Monitor ICM'
                      c_mn '' 'ICM ativo' 0
                      'Verificar manualmente o status do ICM na SMICM'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 25 - SMLG : grupos de logon
*&---------------------------------------------------------------------*
FORM f_chk_25_smlg.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lr_tab  TYPE REF TO data,
        lv_dok  TYPE c LENGTH 1,
        lv_grp  TYPE string,
        lv_srv  TYPE string,
        lv_bad  TYPE i,
        lv_tot  TYPE i,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2,
        lv_find TYPE c LENGTH 1,
        lv_name TYPE string.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any,
                 <lt_srv> TYPE STANDARD TABLE,
                 <ls_srv> TYPE any.

  PERFORM f_exec_item USING '25' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dyn_read USING 'RZLLITAB' lt_w 500 CHANGING lr_tab lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '25' 'SMLG' 'Grupos de logon'
                        c_nv '' 'Servidores ativos' 0
                        'Tabela RZLLITAB indisponivel'.
    EXIT.
  ENDIF.

  PERFORM f_srv_list.
  IF gv_srv_ok = 'X'.
    ASSIGN gt_srv->* TO <lt_srv>.
  ENDIF.
  ASSIGN lr_tab->* TO <lt_tab>.

  LOOP AT <lt_tab> ASSIGNING <ls_tab>.
    PERFORM f_comp USING <ls_tab> 'APPLSERVER' CHANGING lv_srv.
    IF lv_srv IS INITIAL.
      PERFORM f_comp USING <ls_tab> 'SRVNAME' CHANGING lv_srv.
    ENDIF.
    CHECK lv_srv IS NOT INITIAL.
    lv_tot = lv_tot + 1.
    PERFORM f_comp USING <ls_tab> 'GROUPNAME' CHANGING lv_grp.
    IF lv_grp IS INITIAL.
      PERFORM f_comp USING <ls_tab> 'CLASSNAME' CHANGING lv_grp.
    ENDIF.

    CLEAR lv_find.
    IF gv_srv_ok = 'X'.
      LOOP AT <lt_srv> ASSIGNING <ls_srv>.
        PERFORM f_comp USING <ls_srv> 'NAME' CHANGING lv_name.
        IF lv_name = lv_srv.
          lv_find = 'X'.
          EXIT.
        ENDIF.
      ENDLOOP.
    ELSE.
      lv_find = 'X'.
    ENDIF.

    CONDENSE: lv_grp, lv_srv.
    IF lv_find IS INITIAL.
      lv_bad = lv_bad + 1.
      CONCATENATE 'Grupo' lv_grp '-> servidor INATIVO' lv_srv
             INTO lv_txt SEPARATED BY space.
    ELSE.
      CONCATENATE 'Grupo' lv_grp '->' lv_srv
             INTO lv_txt SEPARATED BY space.
    ENDIF.
    PERFORM f_det USING '25' lv_txt.
  ENDLOOP.

  IF lv_bad > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_tot ' atribuicao(oes) de grupo' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_bad ' com servidor inativo' CHANGING lv_aux.
  CONCATENATE lv_txt '/' lv_aux INTO lv_txt SEPARATED BY space.

  PERFORM f_add USING '25' 'SMLG' 'Grupos de logon'
                      lv_stat lv_txt 'Servidores ativos' lv_bad
                      'Grupos de logon apontando para servidores ativos'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 26 - SMMS : servidor de mensagens
*&---------------------------------------------------------------------*
FORM f_chk_26_smms.

  DATA: lv_ok   TYPE c LENGTH 1,
        lv_cnt  TYPE i,
        lv_txt  TYPE string,
        lv_stat TYPE c LENGTH 2.

  FIELD-SYMBOLS <lt_srv> TYPE STANDARD TABLE.

  PERFORM f_exec_item USING '26' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_srv_list.

  IF gv_srv_ok = 'X'.
    ASSIGN gt_srv->* TO <lt_srv>.
    DESCRIBE TABLE <lt_srv> LINES lv_cnt.
    lv_stat = c_ok.
    PERFORM f_num_txt USING lv_cnt ' servidor(es) registrado(s) no message server' CHANGING lv_txt.
  ELSE.
    lv_stat = c_cr.
    lv_txt = 'Message server nao respondeu a consulta de servidores'.
  ENDIF.

  PERFORM f_add USING '26' 'SMMS' 'Monitor do servidor de mensagens'
                      lv_stat lv_txt 'Status verde' lv_cnt
                      'Disponibilidade do message server (lista de instancias)'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 27 - ST02 : buffers (manual)
*&---------------------------------------------------------------------*
FORM f_chk_27_st02.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '27' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '27' 'ST02' 'Display status de buffers'
                      c_mn '' 'Hit ratio >= 98%' 0
                      'Verificar manualmente o %hit e swaps dos buffers na ST02'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 28 - ST04 : performance do banco (manual)
*&---------------------------------------------------------------------*
FORM f_chk_28_st04.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '28' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '28' 'ST04' 'Monitor de performance de BD'
                      c_mn '' 'Sem alertas' 0
                      'Verificar manualmente os alertas de banco na ST04/DBACOCKPIT'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 29 - ST05 : traces ativos (manual)
*&---------------------------------------------------------------------*
FORM f_chk_29_st05.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '29' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '29' 'ST05' 'SQL Trace'
                      c_mn '' 'Sem trace ativo' 0
                      'Verificar manualmente se existem traces ativos na ST05'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 30 - RZ20 : monitoramento CCMS (manual)
*&---------------------------------------------------------------------*
FORM f_chk_30_rz20.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '30' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '30' 'RZ20' 'Monitoramento CCMS'
                      c_mn '' 'Sem alerta aberto' 0
                      'Analisar os alertas abertos do CCMS na RZ20'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 31 - SMGW : monitor de gateway (manual)
*&---------------------------------------------------------------------*
FORM f_chk_31_smgw.

  DATA lv_ok TYPE c LENGTH 1.
  PERFORM f_exec_item USING '31' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_add USING '31' 'SMGW' 'Monitor de gateway'
                      c_mn '' 'Conexoes ativas' 0
                      'Verificar manualmente as conexoes do gateway na SMGW'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 32 - SXI_MONITOR : mensagens XML com erro
*&---------------------------------------------------------------------*
FORM f_chk_32_sxmb.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_w    TYPE tt_where,
        lv_w    TYPE string,
        lv_dats TYPE c LENGTH 8,
        lv_dat  TYPE d,
        lv_tok  TYPE c LENGTH 1,
        lv_fok  TYPE c LENGTH 1,
        lv_dok  TYPE c LENGTH 1,
        lr_tab  TYPE REF TO data,
        lv_sta  TYPE string,
        lv_num  TYPE i,
        lv_err  TYPE i,
        lv_tot  TYPE i,
        lv_txt  TYPE string,
        lv_aux  TYPE string,
        lv_stat TYPE c LENGTH 2.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_tab> TYPE any.

  PERFORM f_exec_item USING '32' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  PERFORM f_dd_tab_existe USING 'SXMSPMAST' CHANGING lv_tok.
  IF lv_tok IS INITIAL.
    PERFORM f_add USING '32' 'SXI_MONITOR' 'Mensagens XML processadas'
                        c_ok 'Integration Engine nao instalado' 'Sem mensagem em erro' 0
                        'Tabela SXMSPMAST inexistente - item nao aplicavel'.
    EXIT.
  ENDIF.

  PERFORM f_dd_fld_existe USING 'SXMSPMAST' 'MSGSTATE' CHANGING lv_fok.
  IF lv_fok IS INITIAL.
    PERFORM f_add USING '32' 'SXI_MONITOR' 'Mensagens XML processadas'
                        c_nv '' 'Sem mensagem em erro' 0
                        'Campo MSGSTATE indisponivel - conferir na SXI_MONITOR'.
    EXIT.
  ENDIF.

  lv_dat  = sy-datum - p_jobdia.
  lv_dats = lv_dat.

  PERFORM f_dd_fld_existe USING 'SXMSPMAST' 'EXEDATE' CHANGING lv_fok.
  IF lv_fok = 'X'.
    CONCATENATE 'EXEDATE >= ''' lv_dats '''' INTO lv_w.
    PERFORM f_w USING lv_w CHANGING lt_w.
  ENDIF.

  PERFORM f_dyn_read USING 'SXMSPMAST' lt_w 5000 CHANGING lr_tab lv_dok.
  IF lv_dok IS INITIAL.
    PERFORM f_add USING '32' 'SXI_MONITOR' 'Mensagens XML processadas'
                        c_nv '' 'Sem mensagem em erro' 0
                        'Falha na leitura da SXMSPMAST'.
    EXIT.
  ENDIF.

  ASSIGN lr_tab->* TO <lt_tab>.

  LOOP AT <lt_tab> ASSIGNING <ls_tab>.
    lv_tot = lv_tot + 1.
    PERFORM f_comp USING <ls_tab> 'MSGSTATE' CHANGING lv_sta.
    PERFORM f_num USING lv_sta CHANGING lv_num.
    " Status de erro do Integration Engine
    IF lv_num = 3 OR lv_num = 14 OR lv_num = 15 OR lv_num = 17 OR
       lv_num = 22 OR lv_num = 25 OR lv_num = 26.
      lv_err = lv_err + 1.
    ENDIF.
  ENDLOOP.

  IF lv_err > 0.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_err ' mensagem(ns) com erro' CHANGING lv_txt.
  PERFORM f_num_txt USING lv_tot ' analisada(s)' CHANGING lv_aux.
  CONCATENATE lv_txt 'de' lv_aux INTO lv_txt SEPARATED BY space.
  PERFORM f_det USING '32' lv_txt.

  PERFORM f_add USING '32' 'SXI_MONITOR' 'Mensagens XML processadas'
                      lv_stat lv_txt 'Sem mensagem em erro' lv_err
                      'Mensagens XML em status de erro na janela analisada'.

ENDFORM.

*&---------------------------------------------------------------------*
*& 33 - SA38 / SSF_ALERT_CERTEXPIRE : validade dos certificados
*&---------------------------------------------------------------------*
FORM f_chk_33_cert.

  DATA: lv_ok   TYPE c LENGTH 1,
        lt_txt  TYPE TABLE OF ty_c255,
        ls_txt  TYPE ty_c255,
        lv_sub  TYPE c LENGTH 1,
        lv_cnt  TYPE i,
        lv_txt  TYPE string,
        lv_stat TYPE c LENGTH 2.

  PERFORM f_exec_item USING '33' CHANGING lv_ok.
  CHECK lv_ok = 'X'.

  IF p_varcrt IS INITIAL.
    PERFORM f_add USING '33' 'SA38' 'Validade dos certificados'
                        c_mn '' 'Sem vencimento proximo' 0
                        'Informe a variante do SSF_ALERT_CERTEXPIRE na tela de selecao para automatizar'.
    EXIT.
  ENDIF.

  PERFORM f_sub_variante USING p_prgcrt p_varcrt CHANGING lt_txt lv_sub.

  IF lv_sub IS INITIAL.
    PERFORM f_add USING '33' 'SA38' 'Validade dos certificados'
                        c_nv '' 'Sem vencimento proximo' 0
                        'Nao foi possivel executar o programa/variante informados'.
    EXIT.
  ENDIF.

  LOOP AT lt_txt INTO ls_txt.
    CHECK ls_txt IS NOT INITIAL.
    lv_cnt = lv_cnt + 1.
    IF lv_cnt <= p_maxdet.
      PERFORM f_det USING '33' ls_txt.
    ENDIF.
  ENDLOOP.

  IF lv_cnt > 1.
    lv_stat = c_al.
  ELSE.
    lv_stat = c_ok.
  ENDIF.

  PERFORM f_num_txt USING lv_cnt ' linha(s) retornada(s) pelo relatorio' CHANGING lv_txt.

  PERFORM f_add USING '33' 'SA38' 'Validade dos certificados'
                      lv_stat lv_txt 'Sem vencimento proximo' lv_cnt
                      'Saida do SSF_ALERT_CERTEXPIRE (conferir os certificados listados)'.

ENDFORM.

"======================================================================
"  R O T I N A S   A U X I L I A R E S
"======================================================================

*&---------------------------------------------------------------------*
*& Verifica se o item foi selecionado na tela
*&---------------------------------------------------------------------*
FORM f_exec_item USING iv_item TYPE clike
              CHANGING cv_ok TYPE c.

  DATA lv_item TYPE n LENGTH 2.

  CLEAR cv_ok.
  lv_item = iv_item.
  IF lv_item IN s_item.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& Inclui uma linha no diagnostico
*&---------------------------------------------------------------------*
FORM f_add USING iv_item   TYPE clike
                 iv_tcode  TYPE clike
                 iv_tarefa TYPE clike
                 iv_status TYPE clike
                 iv_apur   TYPE clike
                 iv_limite TYPE clike
                 iv_qtde   TYPE i
                 iv_det    TYPE clike.

  DATA: ls_res TYPE ty_res,
        ls_col TYPE lvc_s_scol.

  CLEAR ls_res.
  ls_res-item    = iv_item.
  ls_res-tcode   = iv_tcode.
  ls_res-tarefa  = iv_tarefa.
  ls_res-status  = iv_status.
  ls_res-apurado = iv_apur.
  ls_res-limite  = iv_limite.
  ls_res-qtde    = iv_qtde.
  ls_res-detalhe = iv_det.

  CASE iv_status.
    WHEN c_ok.
      ls_res-icone     = icon_led_green.
      ls_res-status_tx = 'NORMAL'.
      ls_col-color-col = 5.
    WHEN c_al.
      ls_res-icone     = icon_led_yellow.
      ls_res-status_tx = 'ALERTA'.
      ls_col-color-col = 3.
    WHEN c_cr.
      ls_res-icone     = icon_led_red.
      ls_res-status_tx = 'CRITICO'.
      ls_col-color-col = 6.
    WHEN c_mn.
      ls_res-icone     = icon_led_inactive.
      ls_res-status_tx = 'VERIFICAR MANUAL'.
      ls_col-color-col = 4.
    WHEN OTHERS.
      ls_res-icone     = icon_led_inactive.
      ls_res-status_tx = 'NAO VERIFICADO'.
      ls_col-color-col = 7.
  ENDCASE.

  ls_col-color-int = 0.
  ls_col-color-inv = 0.
  APPEND ls_col TO ls_res-t_color.

  APPEND ls_res TO gt_res.

ENDFORM.

*&---------------------------------------------------------------------*
*& Inclui uma linha de detalhe
*&---------------------------------------------------------------------*
FORM f_det USING iv_item TYPE clike
                 iv_txt  TYPE clike.

  DATA: ls_det TYPE ty_det,
        lv_seq TYPE i.

  ls_det-item  = iv_item.
  ls_det-texto = iv_txt.

  LOOP AT gt_det TRANSPORTING NO FIELDS WHERE item = ls_det-item.
    lv_seq = lv_seq + 1.
  ENDLOOP.
  ls_det-seq = lv_seq + 1.

  APPEND ls_det TO gt_det.

ENDFORM.

*&---------------------------------------------------------------------*
*& Lista de servidores de aplicacao (carrega uma unica vez)
*&---------------------------------------------------------------------*
FORM f_srv_list.

  DATA: lt_par   TYPE abap_func_parmbind_tab,
        lv_subrc TYPE sy-subrc,
        lv_dok   TYPE c LENGTH 1.

  IF gt_srv IS BOUND.
    EXIT.
  ENDIF.

  PERFORM f_create_tab USING 'MSXXLIST' CHANGING gt_srv lv_dok.
  IF lv_dok IS INITIAL.
    CLEAR gv_srv_ok.
    EXIT.
  ENDIF.

  PERFORM f_par USING abap_func_tables 'LIST' gt_srv CHANGING lt_par.
  PERFORM f_fm_call USING 'TH_SERVER_LIST' CHANGING lt_par lv_subrc.

  IF lv_subrc = 0.
    gv_srv_ok = 'X'.
  ELSE.
    CLEAR gv_srv_ok.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& Lista de work processes de um servidor
*&---------------------------------------------------------------------*
FORM f_wp_list USING iv_srv TYPE clike
            CHANGING cr_wp TYPE REF TO data
                     cv_ok TYPE c.

  DATA: lt_par   TYPE abap_func_parmbind_tab,
        lr_srv   TYPE REF TO data,
        lv_subrc TYPE sy-subrc,
        lv_dok   TYPE c LENGTH 1.

  FIELD-SYMBOLS <lv_srv> TYPE any.

  CLEAR cv_ok.

  PERFORM f_create_tab USING 'WPINFO' CHANGING cr_wp lv_dok.
  IF lv_dok IS INITIAL.
    EXIT.
  ENDIF.

  CREATE DATA lr_srv TYPE c LENGTH 40.
  ASSIGN lr_srv->* TO <lv_srv>.
  <lv_srv> = iv_srv.

  PERFORM f_par USING abap_func_exporting 'SRVNAME' lr_srv CHANGING lt_par.
  PERFORM f_par USING abap_func_tables    'WPLIST'  cr_wp  CHANGING lt_par.
  PERFORM f_fm_call USING 'TH_WPINFO' CHANGING lt_par lv_subrc.

  IF lv_subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& Cria dinamicamente uma tabela interna de um tipo do dicionario
*&---------------------------------------------------------------------*
FORM f_create_tab USING iv_type TYPE clike
               CHANGING cr_tab TYPE REF TO data
                        cv_ok  TYPE c.

  DATA: lv_type TYPE c LENGTH 30,
        lx      TYPE REF TO cx_root.

  CLEAR: cv_ok, cr_tab.
  lv_type = iv_type.
  TRANSLATE lv_type TO UPPER CASE.

  TRY.
      CREATE DATA cr_tab TYPE TABLE OF (lv_type).
      cv_ok = 'X'.
    CATCH cx_root INTO lx.
      CLEAR: cv_ok, cr_tab.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Monta um parametro para a chamada dinamica de modulo de funcao
*&---------------------------------------------------------------------*
FORM f_par USING iv_kind TYPE any
                 iv_name TYPE clike
                 ir_data TYPE REF TO data
        CHANGING ct_par TYPE abap_func_parmbind_tab.

  DATA ls_par TYPE abap_func_parmbind.

  ls_par-kind  = iv_kind.
  ls_par-name  = iv_name.
  ls_par-value = ir_data.

  INSERT ls_par INTO TABLE ct_par.

ENDFORM.

*&---------------------------------------------------------------------*
*& Chamada dinamica e protegida de modulo de funcao
*&---------------------------------------------------------------------*
FORM f_fm_call USING iv_fm TYPE clike
            CHANGING ct_par TYPE abap_func_parmbind_tab
                     cv_subrc TYPE sy-subrc.

  DATA: lt_exc TYPE abap_func_excpbind_tab,
        ls_exc TYPE abap_func_excpbind,
        lv_fm  TYPE rs38l_fnam,
        lv_ok  TYPE c LENGTH 1,
        lx     TYPE REF TO cx_root.

  cv_subrc = 4.
  lv_fm    = iv_fm.

  PERFORM f_fm_existe USING lv_fm CHANGING lv_ok.
  IF lv_ok IS INITIAL.
    EXIT.
  ENDIF.

  ls_exc-name  = 'OTHERS'.
  ls_exc-value = 99.
  INSERT ls_exc INTO TABLE lt_exc.

  TRY.
      CALL FUNCTION lv_fm
        PARAMETER-TABLE ct_par
        EXCEPTION-TABLE lt_exc.
      cv_subrc = sy-subrc.
    CATCH cx_root INTO lx.
      cv_subrc = 8.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Existencia de modulo de funcao / tabela / campo / programa / variante
*&---------------------------------------------------------------------*
FORM f_fm_existe USING iv_fm TYPE clike
              CHANGING cv_ok TYPE c.

  DATA: lv_fm  TYPE rs38l_fnam,
        lv_dum TYPE rs38l_fnam.

  CLEAR cv_ok.
  lv_fm = iv_fm.

  SELECT SINGLE funcname FROM tfdir INTO lv_dum
    WHERE funcname = lv_fm.
  IF sy-subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

FORM f_dd_tab_existe USING iv_tab TYPE clike
                  CHANGING cv_ok TYPE c.

  DATA: lv_tab TYPE tabname,
        lv_dum TYPE tabname.

  CLEAR cv_ok.
  lv_tab = iv_tab.
  TRANSLATE lv_tab TO UPPER CASE.

  SELECT SINGLE tabname FROM dd02l INTO lv_dum
    WHERE tabname = lv_tab AND as4local = 'A'.
  IF sy-subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

FORM f_dd_fld_existe USING iv_tab TYPE clike
                           iv_fld TYPE clike
                  CHANGING cv_ok TYPE c.

  DATA: lv_tab TYPE tabname,
        lv_fld TYPE fieldname,
        lv_dum TYPE fieldname.

  CLEAR cv_ok.
  lv_tab = iv_tab.
  lv_fld = iv_fld.
  TRANSLATE: lv_tab TO UPPER CASE, lv_fld TO UPPER CASE.

  SELECT SINGLE fieldname FROM dd03l INTO lv_dum
    WHERE tabname = lv_tab AND fieldname = lv_fld AND as4local = 'A'.
  IF sy-subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

FORM f_prog_existe USING iv_prog TYPE clike
                CHANGING cv_ok TYPE c.

  DATA: lv_prog TYPE progname,
        lv_dum  TYPE progname.

  CLEAR cv_ok.
  lv_prog = iv_prog.
  TRANSLATE lv_prog TO UPPER CASE.

  SELECT SINGLE name FROM trdir INTO lv_dum
    WHERE name = lv_prog.
  IF sy-subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

FORM f_vari_existe USING iv_prog TYPE clike
                         iv_vari TYPE clike
                CHANGING cv_ok TYPE c.

  DATA: lv_prog TYPE varid-report,
        lv_vari TYPE varid-variant,
        lv_dum  TYPE varid-variant.

  CLEAR cv_ok.
  lv_prog = iv_prog.
  lv_vari = iv_vari.
  TRANSLATE: lv_prog TO UPPER CASE, lv_vari TO UPPER CASE.

  SELECT SINGLE variant FROM varid INTO lv_dum
    WHERE report = lv_prog AND variant = lv_vari.
  IF sy-subrc = 0.
    cv_ok = 'X'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& Contagem dinamica em tabela do dicionario
*&---------------------------------------------------------------------*
FORM f_dyn_count USING iv_tab TYPE clike
                       it_w   TYPE tt_where
              CHANGING cv_cnt TYPE i
                       cv_ok  TYPE c.

  DATA: lv_tab TYPE tabname,
        lv_dok TYPE c LENGTH 1,
        lx     TYPE REF TO cx_root.

  CLEAR: cv_cnt, cv_ok.
  lv_tab = iv_tab.
  TRANSLATE lv_tab TO UPPER CASE.

  PERFORM f_dd_tab_existe USING lv_tab CHANGING lv_dok.
  IF lv_dok IS INITIAL.
    EXIT.
  ENDIF.

  TRY.
      IF it_w IS INITIAL.
        SELECT COUNT(*) FROM (lv_tab).
      ELSE.
        SELECT COUNT(*) FROM (lv_tab) WHERE (it_w).
      ENDIF.
      cv_cnt = sy-dbcnt.
      cv_ok  = 'X'.
    CATCH cx_root INTO lx.
      CLEAR: cv_cnt, cv_ok.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Leitura dinamica (limitada) de tabela do dicionario
*&---------------------------------------------------------------------*
FORM f_dyn_read USING iv_tab TYPE clike
                      it_w   TYPE tt_where
                      iv_max TYPE i
             CHANGING cr_tab TYPE REF TO data
                      cv_ok  TYPE c.

  DATA: lv_tab TYPE tabname,
        lv_dok TYPE c LENGTH 1,
        lr_ws  TYPE REF TO data,
        lv_n   TYPE i,
        lv_max TYPE i,
        lx     TYPE REF TO cx_root.

  FIELD-SYMBOLS: <lt_tab> TYPE STANDARD TABLE,
                 <ls_ws>  TYPE any.

  CLEAR: cv_ok, cr_tab.
  lv_tab = iv_tab.
  TRANSLATE lv_tab TO UPPER CASE.

  lv_max = iv_max.
  IF lv_max <= 0.
    lv_max = 50.
  ENDIF.

  PERFORM f_dd_tab_existe USING lv_tab CHANGING lv_dok.
  IF lv_dok IS INITIAL.
    EXIT.
  ENDIF.

  TRY.
      CREATE DATA cr_tab TYPE TABLE OF (lv_tab).
      CREATE DATA lr_ws  TYPE (lv_tab).
      ASSIGN cr_tab->* TO <lt_tab>.
      ASSIGN lr_ws->*  TO <ls_ws>.

      IF it_w IS INITIAL.
        SELECT * FROM (lv_tab) INTO <ls_ws>.
          APPEND <ls_ws> TO <lt_tab>.
          lv_n = lv_n + 1.
          IF lv_n >= lv_max.
            EXIT.
          ENDIF.
        ENDSELECT.
      ELSE.
        SELECT * FROM (lv_tab) INTO <ls_ws> WHERE (it_w).
          APPEND <ls_ws> TO <lt_tab>.
          lv_n = lv_n + 1.
          IF lv_n >= lv_max.
            EXIT.
          ENDIF.
        ENDSELECT.
      ENDIF.

      cv_ok = 'X'.
    CATCH cx_root INTO lx.
      CLEAR: cv_ok, cr_tab.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Le um componente de uma estrutura como string
*&---------------------------------------------------------------------*
FORM f_comp USING is_str TYPE any
                  iv_nam TYPE clike
         CHANGING cv_val TYPE string.

  DATA lx TYPE REF TO cx_root.
  FIELD-SYMBOLS <lv_f> TYPE any.

  CLEAR cv_val.
  ASSIGN COMPONENT iv_nam OF STRUCTURE is_str TO <lv_f>.
  IF sy-subrc = 0.
    TRY.
        cv_val = <lv_f>.
      CATCH cx_root INTO lx.
        CLEAR cv_val.
    ENDTRY.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& Converte texto em inteiro (protegido)
*&---------------------------------------------------------------------*
FORM f_num USING iv_val TYPE clike
        CHANGING cv_num TYPE i.

  DATA: lv_txt TYPE string,
        lx     TYPE REF TO cx_root.

  CLEAR cv_num.
  lv_txt = iv_val.
  CONDENSE lv_txt NO-GAPS.
  IF lv_txt IS INITIAL.
    EXIT.
  ENDIF.

  TRY.
      cv_num = lv_txt.
    CATCH cx_root INTO lx.
      CLEAR cv_num.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Monta texto "numero + sufixo"
*&---------------------------------------------------------------------*
FORM f_num_txt USING iv_num TYPE i
                     iv_suf TYPE clike
            CHANGING cv_txt TYPE string.

  DATA lv_n TYPE string.

  lv_n = iv_num.
  CONDENSE lv_n.
  CONCATENATE lv_n iv_suf INTO cv_txt.

ENDFORM.

*&---------------------------------------------------------------------*
*& Formata percentual
*&---------------------------------------------------------------------*
FORM f_pct_txt USING iv_pct TYPE p
            CHANGING cv_txt TYPE string.

  DATA lv_c TYPE c LENGTH 12.

  WRITE iv_pct TO lv_c DECIMALS 2.
  CONDENSE lv_c.
  CONCATENATE lv_c '%' INTO cv_txt.

ENDFORM.

*&---------------------------------------------------------------------*
*& Extrai o maior percentual (nn%) de uma linha de texto
*&---------------------------------------------------------------------*
FORM f_pct_extrai USING iv_line TYPE clike
               CHANGING cv_pct TYPE i.

  DATA: lv_txt TYPE string,
        lv_len TYPE i,
        lv_i   TYPE i,
        lv_ini TYPE i,
        lv_c   TYPE c LENGTH 1,
        lv_num TYPE string,
        lv_val TYPE i.

  CLEAR cv_pct.
  lv_txt = iv_line.
  lv_len = strlen( lv_txt ).

  lv_i = 0.
  WHILE lv_i < lv_len.
    lv_c = lv_txt+lv_i(1).
    IF lv_c = '%'.
      " volta acumulando os digitos a esquerda do sinal de %
      CLEAR lv_num.
      lv_ini = lv_i - 1.
      WHILE lv_ini >= 0.
        lv_c = lv_txt+lv_ini(1).
        IF lv_c CA '0123456789'.
          CONCATENATE lv_c lv_num INTO lv_num.
          lv_ini = lv_ini - 1.
        ELSE.
          EXIT.
        ENDIF.
      ENDWHILE.
      IF lv_num IS NOT INITIAL.
        PERFORM f_num USING lv_num CHANGING lv_val.
        IF lv_val > cv_pct AND lv_val <= 100.
          cv_pct = lv_val.
        ENDIF.
      ENDIF.
    ENDIF.
    lv_i = lv_i + 1.
  ENDWHILE.

ENDFORM.

*&---------------------------------------------------------------------*
*& Acrescenta uma linha na condicao WHERE dinamica
*&---------------------------------------------------------------------*
FORM f_w USING iv_txt TYPE clike
      CHANGING ct_w TYPE tt_where.

  DATA ls_w TYPE ty_where.

  ls_w = iv_txt.
  APPEND ls_w TO ct_w.

ENDFORM.

*&---------------------------------------------------------------------*
*& Diferenca em minutos entre data/hora informada e agora
*&---------------------------------------------------------------------*
FORM f_diff_min USING iv_dat TYPE d
                      iv_tim TYPE t
             CHANGING cv_min TYPE i.

  DATA: lv_dias TYPE i,
        lv_seg  TYPE i.

  CLEAR cv_min.
  IF iv_dat IS INITIAL.
    EXIT.
  ENDIF.

  lv_dias = sy-datum - iv_dat.
  lv_seg  = sy-uzeit - iv_tim.
  cv_min  = lv_dias * 1440 + lv_seg / 60.

ENDFORM.

*&---------------------------------------------------------------------*
*& Executa um programa com variante e devolve a lista em texto
*&---------------------------------------------------------------------*
FORM f_sub_variante USING iv_prog TYPE clike
                          iv_vari TYPE clike
                 CHANGING ct_txt TYPE STANDARD TABLE
                          cv_ok  TYPE c.

  DATA: lv_prog TYPE sy-repid,
        lv_vari TYPE varid-variant,
        lv_pok  TYPE c LENGTH 1,
        lv_vok  TYPE c LENGTH 1,
        lt_list TYPE TABLE OF abaplist,
        lx      TYPE REF TO cx_root.

  CLEAR: cv_ok, ct_txt.
  lv_prog = iv_prog.
  lv_vari = iv_vari.
  TRANSLATE: lv_prog TO UPPER CASE, lv_vari TO UPPER CASE.

  PERFORM f_prog_existe USING lv_prog CHANGING lv_pok.
  PERFORM f_vari_existe USING lv_prog lv_vari CHANGING lv_vok.
  IF lv_pok IS INITIAL OR lv_vok IS INITIAL.
    EXIT.
  ENDIF.

  TRY.
      SUBMIT (lv_prog) USING SELECTION-SET lv_vari
             EXPORTING LIST TO MEMORY
             AND RETURN.                              "#EC CI_SUBMIT

      CALL FUNCTION 'LIST_FROM_MEMORY'
        TABLES
          listobject = lt_list
        EXCEPTIONS
          OTHERS     = 1.

      IF sy-subrc <> 0 OR lt_list IS INITIAL.
        EXIT.
      ENDIF.

      CALL FUNCTION 'LIST_TO_ASCI'
        TABLES
          listasci   = ct_txt
          listobject = lt_list
        EXCEPTIONS
          OTHERS     = 1.

      IF sy-subrc = 0.
        cv_ok = 'X'.
      ENDIF.

    CATCH cx_root INTO lx.
      CLEAR cv_ok.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Consolida os contadores e o veredito geral
*&---------------------------------------------------------------------*
FORM f_resumo.

  DATA ls_res TYPE ty_res.

  CLEAR: gv_n_ok, gv_n_al, gv_n_cr, gv_n_mn, gv_n_nv.

  LOOP AT gt_res INTO ls_res.
    CASE ls_res-status.
      WHEN c_ok. gv_n_ok = gv_n_ok + 1.
      WHEN c_al. gv_n_al = gv_n_al + 1.
      WHEN c_cr. gv_n_cr = gv_n_cr + 1.
      WHEN c_mn. gv_n_mn = gv_n_mn + 1.
      WHEN OTHERS. gv_n_nv = gv_n_nv + 1.
    ENDCASE.
  ENDLOOP.

  IF gv_n_cr > 0.
    gv_verd = 'CRITICO'.
  ELSEIF gv_n_al > 0.
    gv_verd = 'ATENCAO'.
  ELSE.
    gv_verd = 'NORMAL'.
  ENDIF.

ENDFORM.

"======================================================================
"  S A I D A   ( A L V   /   L I S T A )
"======================================================================
FORM f_exibir_alv.

  DATA: lo_alv   TYPE REF TO cl_salv_table,
        lo_cols  TYPE REF TO cl_salv_columns_table,
        lo_col   TYPE REF TO cl_salv_column_table,
        lo_func  TYPE REF TO cl_salv_functions_list,
        lo_disp  TYPE REF TO cl_salv_display_settings,
        lo_evt   TYPE REF TO cl_salv_events_table,
        lo_head  TYPE REF TO cl_salv_form_layout_grid,
        lo_lbl   TYPE REF TO cl_salv_form_label,
        lo_txt   TYPE REF TO cl_salv_form_text,
        lv_head  TYPE lvc_title,
        lv_aux   TYPE string,
        lx       TYPE REF TO cx_root.

  IF gt_res IS INITIAL.
    MESSAGE 'Nenhum item selecionado para execucao' TYPE 'S'.
    EXIT.
  ENDIF.

  TRY.
      cl_salv_table=>factory(
        IMPORTING r_salv_table = lo_alv
        CHANGING  t_table      = gt_res ).

      lo_func = lo_alv->get_functions( ).
      lo_func->set_all( abap_true ).

      lo_cols = lo_alv->get_columns( ).
      lo_cols->set_optimize( abap_true ).
      lo_cols->set_color_column( 'T_COLOR' ).

      TRY.
          lo_col ?= lo_cols->get_column( 'ICONE' ).
          lo_col->set_icon( if_salv_c_bool_sap=>true ).
        CATCH cx_root.
      ENDTRY.

      PERFORM f_col USING lo_cols 'ITEM'      'Item'      'Item'       'Item do check list'.
      PERFORM f_col USING lo_cols 'TCODE'     'Transacao' 'Transacao'  'Transacao / programa'.
      PERFORM f_col USING lo_cols 'TAREFA'    'Tarefa'    'Tarefa'     'Tarefa do check list'.
      PERFORM f_col USING lo_cols 'ICONE'     'St.'       'Status'     'Status'.
      PERFORM f_col USING lo_cols 'STATUS'    'Cod.'      'Codigo'     'Codigo do status'.
      PERFORM f_col USING lo_cols 'STATUS_TX' 'Situacao'  'Situacao'   'Situacao apurada'.
      PERFORM f_col USING lo_cols 'APURADO'   'Apurado'   'Apurado'    'Valor apurado'.
      PERFORM f_col USING lo_cols 'LIMITE'    'Criterio'  'Criterio'   'Criterio / limite utilizado'.
      PERFORM f_col USING lo_cols 'QTDE'      'Qtde'      'Quantidade' 'Quantidade de ocorrencias'.
      PERFORM f_col USING lo_cols 'DETALHE'   'Detalhe'   'Detalhe'    'Observacao'.

      lo_disp = lo_alv->get_display_settings( ).
      lo_disp->set_striped_pattern( abap_true ).
      CONCATENATE 'Check List Diario SAP -' sy-sysid '/' sy-mandt
                  '- Situacao geral:' gv_verd
             INTO lv_aux SEPARATED BY space.
      lv_head = lv_aux.
      lo_disp->set_list_header( lv_head ).

      " Cabecalho com o resumo
      CREATE OBJECT lo_head.
      lo_lbl = lo_head->create_label( row = 1 column = 1 ).
      lo_lbl->set_text( 'Sistema / Mandante' ).
      lo_txt = lo_head->create_text( row = 1 column = 2 ).
      CONCATENATE sy-sysid '/' sy-mandt '/' sy-host INTO lv_aux
             SEPARATED BY space.
      lo_txt->set_text( lv_aux ).

      lo_lbl = lo_head->create_label( row = 2 column = 1 ).
      lo_lbl->set_text( 'Data / Hora / Usuario' ).
      lo_txt = lo_head->create_text( row = 2 column = 2 ).
      PERFORM f_data_hora CHANGING lv_aux.
      lo_txt->set_text( lv_aux ).

      lo_lbl = lo_head->create_label( row = 3 column = 1 ).
      lo_lbl->set_text( 'Resumo' ).
      lo_txt = lo_head->create_text( row = 3 column = 2 ).
      PERFORM f_resumo_txt CHANGING lv_aux.
      lo_txt->set_text( lv_aux ).

      lo_alv->set_top_of_list( lo_head ).

      lo_evt = lo_alv->get_event( ).
      SET HANDLER lcl_handler=>on_double_click FOR lo_evt.

      lo_alv->display( ).

    CATCH cx_root INTO lx.
      gv_msg = lx->get_text( ).
      MESSAGE gv_msg TYPE 'I'.
      PERFORM f_exibir_lista.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Textos de uma coluna do ALV
*&---------------------------------------------------------------------*
FORM f_col USING io_cols TYPE REF TO cl_salv_columns_table
                 iv_name TYPE clike
                 iv_s    TYPE clike
                 iv_m    TYPE clike
                 iv_l    TYPE clike.

  DATA: lo_col TYPE REF TO cl_salv_column,
        lv_s   TYPE scrtext_s,
        lv_m   TYPE scrtext_m,
        lv_l   TYPE scrtext_l,
        lv_nam TYPE lvc_fname.

  lv_nam = iv_name.
  lv_s   = iv_s.
  lv_m   = iv_m.
  lv_l   = iv_l.

  TRY.
      lo_col = io_cols->get_column( lv_nam ).
      lo_col->set_short_text( lv_s ).
      lo_col->set_medium_text( lv_m ).
      lo_col->set_long_text( lv_l ).
    CATCH cx_root.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Popup com os detalhes de um item (duplo clique)
*&---------------------------------------------------------------------*
FORM f_popup_detalhe USING is_res TYPE ty_res.

  DATA: lt_pop  TYPE TABLE OF ty_det,
        lo_alv  TYPE REF TO cl_salv_table,
        lo_cols TYPE REF TO cl_salv_columns_table,
        lo_disp TYPE REF TO cl_salv_display_settings,
        lv_head TYPE lvc_title,
        lv_aux  TYPE string,
        lx      TYPE REF TO cx_root.

  LOOP AT gt_det INTO gs_det WHERE item = is_res-item.
    APPEND gs_det TO lt_pop.
  ENDLOOP.

  IF lt_pop IS INITIAL.
    MESSAGE 'Item sem detalhes registrados' TYPE 'S'.
    EXIT.
  ENDIF.

  TRY.
      cl_salv_table=>factory(
        IMPORTING r_salv_table = lo_alv
        CHANGING  t_table      = lt_pop ).

      lo_cols = lo_alv->get_columns( ).
      lo_cols->set_optimize( abap_true ).

      PERFORM f_col USING lo_cols 'ITEM'  'Item'    'Item'    'Item'.
      PERFORM f_col USING lo_cols 'SEQ'   'Seq'     'Seq.'    'Sequencia'.
      PERFORM f_col USING lo_cols 'TEXTO' 'Detalhe' 'Detalhe' 'Detalhe'.

      CONCATENATE 'Item' is_res-item '-' is_res-tcode '-' is_res-tarefa
             INTO lv_aux SEPARATED BY space.
      lv_head = lv_aux.
      lo_disp = lo_alv->get_display_settings( ).
      lo_disp->set_list_header( lv_head ).

      lo_alv->set_screen_popup( start_column = 5
                                end_column   = 140
                                start_line   = 3
                                end_line     = 25 ).
      lo_alv->display( ).

    CATCH cx_root INTO lx.
      gv_msg = lx->get_text( ).
      MESSAGE gv_msg TYPE 'I'.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Saida em lista classica (execucao em background / spool)
*&---------------------------------------------------------------------*
FORM f_exibir_lista.

  DATA: ls_res TYPE ty_res,
        ls_det TYPE ty_det,
        lv_aux TYPE string.

  WRITE: / 'CHECK LIST DIARIO SAP'.
  ULINE.
  PERFORM f_data_hora CHANGING lv_aux.
  WRITE: / 'Sistema :', sy-sysid, '/ Mandante:', sy-mandt, '/ Host:', sy-host.
  WRITE: / 'Execucao:', lv_aux.
  PERFORM f_resumo_txt CHANGING lv_aux.
  WRITE: / 'Resumo  :', lv_aux.
  WRITE: / 'Situacao:', gv_verd.
  ULINE.

  LOOP AT gt_res INTO ls_res.
    WRITE: / ls_res-item, ls_res-tcode, ls_res-status_tx,
             ls_res-tarefa, ls_res-apurado.
    LOOP AT gt_det INTO ls_det WHERE item = ls_res-item.
      WRITE: /8 '-', ls_det-texto.
    ENDLOOP.
  ENDLOOP.

ENDFORM.

*&---------------------------------------------------------------------*
*& Textos auxiliares (data/hora e resumo)
*&---------------------------------------------------------------------*
FORM f_data_hora CHANGING cv_txt TYPE string.

  DATA: lv_dt TYPE c LENGTH 10,
        lv_hr TYPE c LENGTH 8.

  WRITE sy-datum TO lv_dt DD/MM/YYYY.
  WRITE sy-uzeit TO lv_hr USING EDIT MASK '__:__:__'.
  CONCATENATE lv_dt lv_hr '-' sy-uname INTO cv_txt SEPARATED BY space.

ENDFORM.

FORM f_resumo_txt CHANGING cv_txt TYPE string.

  DATA: lv_ok TYPE string,
        lv_al TYPE string,
        lv_cr TYPE string,
        lv_mn TYPE string,
        lv_nv TYPE string.

  lv_ok = gv_n_ok. lv_al = gv_n_al. lv_cr = gv_n_cr.
  lv_mn = gv_n_mn. lv_nv = gv_n_nv.
  CONDENSE: lv_ok, lv_al, lv_cr, lv_mn, lv_nv.

  CONCATENATE lv_ok 'normal(is) /' lv_al 'alerta(s) /' lv_cr 'critico(s) /'
              lv_mn 'manual(is) /' lv_nv 'nao verificado(s)'
         INTO cv_txt SEPARATED BY space.

ENDFORM.

"======================================================================
"  E - M A I L
"======================================================================
FORM f_enviar_email.

  DATA: lo_send  TYPE REF TO cl_bcs,
        lo_doc   TYPE REF TO cl_document_bcs,
        lo_rec   TYPE REF TO if_recipient_bcs,
        lo_sndr  TYPE REF TO if_sender_bcs,
        lv_subj  TYPE so_obj_des,
        lv_aux   TYPE string,
        lv_sent  TYPE abap_bool,
        lv_att   TYPE so_obj_des,
        lv_addr  TYPE ad_smtpadr,
        ls_dest  LIKE LINE OF s_dest,
        lv_qtd   TYPE i,
        lx       TYPE REF TO cx_root.

  " So envia quando ha pendencia, se assim configurado
  IF p_soerr = 'X' AND gv_n_al = 0 AND gv_n_cr = 0 AND gv_n_nv = 0.
    MESSAGE 'Sem pendencias - e-mail nao enviado (conforme parametro)' TYPE 'S'.
    EXIT.
  ENDIF.

  DESCRIBE TABLE s_dest LINES lv_qtd.
  IF lv_qtd = 0.
    MESSAGE 'Informe ao menos um destinatario de e-mail' TYPE 'S'.
    EXIT.
  ENDIF.

  PERFORM f_html_montar.
  IF p_anexo = 'X'.
    PERFORM f_csv_montar.
  ENDIF.

  " Assunto: [SID/MANDT] assunto - dd.mm.aaaa - situacao
  CLEAR lv_aux.
  CONCATENATE '[' sy-sysid '/' sy-mandt '] ' p_assun ' - ' gv_verd
         INTO lv_aux.
  CONDENSE lv_aux.
  lv_subj = lv_aux.

  TRY.
      lo_send = cl_bcs=>create_persistent( ).

      lo_doc = cl_document_bcs=>create_document(
                 i_type    = 'HTM'
                 i_text    = gt_html
                 i_subject = lv_subj ).

      IF p_anexo = 'X' AND gt_csv IS NOT INITIAL.
        lv_att = 'checklist_diario'.
        lo_doc->add_attachment(
          i_attachment_type    = 'CSV'
          i_attachment_subject = lv_att
          i_att_content_text   = gt_csv ).
      ENDIF.

      lo_send->set_document( lo_doc ).

      IF p_reme IS NOT INITIAL.
        lv_addr = p_reme.
        lo_sndr = cl_cam_address_bcs=>create_internet_address( lv_addr ).
        lo_send->set_sender( lo_sndr ).
      ENDIF.

      LOOP AT s_dest INTO ls_dest.
        CHECK ls_dest-low IS NOT INITIAL.
        lv_addr = ls_dest-low.
        lo_rec = cl_cam_address_bcs=>create_internet_address( lv_addr ).
        lo_send->add_recipient( i_recipient = lo_rec ).
      ENDLOOP.

      lo_send->set_send_immediately( abap_true ).
      lv_sent = lo_send->send( i_with_error_screen = abap_false ).

      IF lv_sent = abap_true.
        COMMIT WORK.
        MESSAGE 'Check list enviado por e-mail' TYPE 'S'.
      ELSE.
        MESSAGE 'Nao foi possivel enviar o e-mail (verificar SOST/SCOT)' TYPE 'S'.
      ENDIF.

    CATCH cx_root INTO lx.
      gv_msg = lx->get_text( ).
      MESSAGE gv_msg TYPE 'S'.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Monta o corpo do e-mail em HTML
*&---------------------------------------------------------------------*
FORM f_html_montar.

  DATA: ls_res TYPE ty_res,
        ls_det TYPE ty_det,
        lv_l   TYPE string,
        lv_cor TYPE string,
        lv_aux TYPE string,
        lv_txt TYPE string,
        lv_n   TYPE i.

  CLEAR gt_html.

  PERFORM f_h USING '<html><head><meta charset="utf-8"></head>'.
  PERFORM f_h USING '<body style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#333;">'.

  " ---- Cabecalho
  lv_l = '<h2 style="margin:0 0 4px 0;">Check List Diario - Sistemas SAP</h2>'.
  PERFORM f_h USING lv_l.

  CONCATENATE sy-sysid '/' sy-mandt '/' sy-host INTO lv_aux
         SEPARATED BY space.
  CONCATENATE '<p style="margin:0;"><b>Sistema:</b> ' lv_aux '</p>' INTO lv_l.
  PERFORM f_h USING lv_l.

  PERFORM f_data_hora CHANGING lv_aux.
  CONCATENATE '<p style="margin:0;"><b>Execucao:</b> ' lv_aux '</p>' INTO lv_l.
  PERFORM f_h USING lv_l.

  " ---- Situacao geral
  CASE gv_verd.
    WHEN 'CRITICO'. lv_cor = '#c0392b'.
    WHEN 'ATENCAO'. lv_cor = '#d68910'.
    WHEN OTHERS.    lv_cor = '#1e8449'.
  ENDCASE.

  CONCATENATE '<p style="margin:8px 0;"><span style="background:' lv_cor
              ';color:#fff;padding:4px 10px;border-radius:3px;">'
              'SITUACAO GERAL: ' gv_verd '</span></p>'
         INTO lv_l.
  PERFORM f_h USING lv_l.

  PERFORM f_resumo_txt CHANGING lv_aux.
  CONCATENATE '<p style="margin:0 0 10px 0;">' lv_aux '</p>' INTO lv_l.
  PERFORM f_h USING lv_l.

  " ---- Tabela principal
  PERFORM f_h USING '<table cellspacing="0" cellpadding="5" border="0" style="border-collapse:collapse;width:100%;">'.
  PERFORM f_h USING '<tr style="background:#34495e;color:#fff;text-align:left;">'.
  PERFORM f_h USING '<th>Item</th><th>Transacao</th><th>Tarefa</th>'.
  PERFORM f_h USING '<th>Situacao</th><th>Apurado</th><th>Criterio</th>'.
  PERFORM f_h USING '</tr>'.

  LOOP AT gt_res INTO ls_res.
    CASE ls_res-status.
      WHEN c_ok. lv_cor = '#e8f6ef'.
      WHEN c_al. lv_cor = '#fdf3e3'.
      WHEN c_cr. lv_cor = '#fbe6e4'.
      WHEN c_mn. lv_cor = '#eef2f7'.
      WHEN OTHERS. lv_cor = '#f4f4f4'.
    ENDCASE.

    CONCATENATE '<tr style="background:' lv_cor ';border-bottom:1px solid #ddd;">'
           INTO lv_l.
    PERFORM f_h USING lv_l.

    lv_aux = ls_res-item.
    CONCATENATE '<td align="center">' lv_aux '</td>' INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_esc USING ls_res-tcode CHANGING lv_aux.
    CONCATENATE '<td>' lv_aux '</td>' INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_esc USING ls_res-tarefa CHANGING lv_aux.
    CONCATENATE '<td>' lv_aux '</td>' INTO lv_l.
    PERFORM f_h USING lv_l.

    CASE ls_res-status.
      WHEN c_ok. lv_cor = '#1e8449'.
      WHEN c_al. lv_cor = '#d68910'.
      WHEN c_cr. lv_cor = '#c0392b'.
      WHEN OTHERS. lv_cor = '#5d6d7e'.
    ENDCASE.
    PERFORM f_esc USING ls_res-status_tx CHANGING lv_aux.
    CONCATENATE '<td><b style="color:' lv_cor ';">' lv_aux '</b></td>'
           INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_esc USING ls_res-apurado CHANGING lv_aux.
    CONCATENATE '<td>' lv_aux '</td>' INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_esc USING ls_res-limite CHANGING lv_aux.
    CONCATENATE '<td>' lv_aux '</td>' INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_h USING '</tr>'.
  ENDLOOP.

  PERFORM f_h USING '</table>'.

  " ---- Detalhes dos itens com pendencia
  PERFORM f_h USING '<h3 style="margin:16px 0 4px 0;">Detalhes dos itens com pendencia</h3>'.

  CLEAR lv_n.
  LOOP AT gt_res INTO ls_res
       WHERE status = c_al OR status = c_cr OR status = c_nv.

    lv_n = lv_n + 1.
    PERFORM f_esc USING ls_res-tarefa CHANGING lv_aux.
    lv_txt = ls_res-item.
    CONCATENATE '<p style="margin:10px 0 2px 0;"><b>Item ' lv_txt ' - '
                ls_res-tcode ' - ' lv_aux '</b></p>' INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_esc USING ls_res-detalhe CHANGING lv_aux.
    CONCATENATE '<p style="margin:0 0 4px 0;color:#555;">' lv_aux '</p>'
           INTO lv_l.
    PERFORM f_h USING lv_l.

    PERFORM f_h USING '<ul style="margin:0 0 0 16px;padding:0;">'.
    LOOP AT gt_det INTO ls_det WHERE item = ls_res-item.
      IF ls_det-seq > p_maxdet.
        EXIT.
      ENDIF.
      PERFORM f_esc USING ls_det-texto CHANGING lv_aux.
      CONCATENATE '<li>' lv_aux '</li>' INTO lv_l.
      PERFORM f_h USING lv_l.
    ENDLOOP.
    PERFORM f_h USING '</ul>'.
  ENDLOOP.

  IF lv_n = 0.
    PERFORM f_h USING '<p>Nenhuma pendencia identificada nos itens automatizados.</p>'.
  ENDIF.

  " ---- Rodape
  PERFORM f_h USING '<p style="margin-top:18px;font-size:11px;color:#888;">'.
  PERFORM f_h USING 'Mensagem gerada automaticamente pelo programa ZBASISCHECK (SE38).'.
  PERFORM f_h USING 'Os itens marcados como VERIFICAR MANUAL nao possuem coleta'.
  PERFORM f_h USING 'automatica e devem ser conferidos na transacao indicada.'.
  PERFORM f_h USING '</p></body></html>'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Acrescenta uma linha ao corpo HTML (quebra em 255 caracteres)
*&---------------------------------------------------------------------*
FORM f_h USING iv_txt TYPE clike.

  DATA: lv_txt TYPE string,
        ls_ln  TYPE soli,
        lv_pos TYPE i,
        lv_c   TYPE c LENGTH 1.

  lv_txt = iv_txt.

  WHILE strlen( lv_txt ) > 255.
    lv_pos = 255.
    WHILE lv_pos > 0.
      lv_c = lv_txt+lv_pos(1).
      IF lv_c = space.
        EXIT.
      ENDIF.
      lv_pos = lv_pos - 1.
    ENDWHILE.
    IF lv_pos <= 0.
      lv_pos = 255.
    ENDIF.
    ls_ln-line = lv_txt(lv_pos).
    APPEND ls_ln TO gt_html.
    lv_txt = lv_txt+lv_pos.
    SHIFT lv_txt LEFT DELETING LEADING space.
  ENDWHILE.

  ls_ln-line = lv_txt.
  APPEND ls_ln TO gt_html.

ENDFORM.

*&---------------------------------------------------------------------*
*& Escapa caracteres especiais do HTML
*&---------------------------------------------------------------------*
FORM f_esc USING iv_txt TYPE clike
        CHANGING cv_txt TYPE string.

  cv_txt = iv_txt.
  REPLACE ALL OCCURRENCES OF '&' IN cv_txt WITH '&amp;'.
  REPLACE ALL OCCURRENCES OF '<' IN cv_txt WITH '&lt;'.
  REPLACE ALL OCCURRENCES OF '>' IN cv_txt WITH '&gt;'.
  CONDENSE cv_txt.

ENDFORM.

*&---------------------------------------------------------------------*
*& Monta o anexo CSV (separador ";")
*&---------------------------------------------------------------------*
FORM f_csv_montar.

  DATA: ls_res TYPE ty_res,
        ls_det TYPE ty_det,
        ls_ln  TYPE soli,
        lv_l   TYPE string,
        lv_qtd TYPE string,
        lv_aux TYPE string.

  CLEAR gt_csv.

  ls_ln-line = 'Item;Transacao;Tarefa;Situacao;Apurado;Criterio;Qtde;Detalhe'.
  APPEND ls_ln TO gt_csv.

  LOOP AT gt_res INTO ls_res.
    lv_qtd = ls_res-qtde.
    CONDENSE lv_qtd.
    CONCATENATE ls_res-item ';' ls_res-tcode ';' ls_res-tarefa ';'
                ls_res-status_tx ';' ls_res-apurado ';' ls_res-limite ';'
                lv_qtd ';' ls_res-detalhe
           INTO lv_l.
    ls_ln-line = lv_l.
    APPEND ls_ln TO gt_csv.
  ENDLOOP.

  ls_ln-line = ''.
  APPEND ls_ln TO gt_csv.
  ls_ln-line = 'Item;Seq;Detalhe'.
  APPEND ls_ln TO gt_csv.

  LOOP AT gt_det INTO ls_det.
    lv_aux = ls_det-seq.
    CONDENSE lv_aux.
    CONCATENATE ls_det-item ';' lv_aux ';' ls_det-texto INTO lv_l.
    ls_ln-line = lv_l.
    APPEND ls_ln TO gt_csv.
  ENDLOOP.

ENDFORM.

"======================================================================
"  A G E N D A M E N T O   D O   J O B   D I A R I O
"----------------------------------------------------------------------
"  Iniciar  - cria um job periodico (a cada p_jdias dias, por default
"             todo dia as 06:00) que roda este mesmo programa em
"             background e envia o check list por e-mail.
"  Parar    - interrompe a execucao em andamento e remove os
"             agendamentos futuros do job.
"  Situacao - mostra as execucoes e o proximo agendamento (como a SM37).
"======================================================================

*&---------------------------------------------------------------------*
*& Iniciar: agenda o job periodico com a selecao atual da tela
*&---------------------------------------------------------------------*
FORM f_job_agendar.

  DATA: lt_par   TYPE TABLE OF rsparams,
        lv_count TYPE tbtcjob-jobcount,
        lv_name  TYPE tbtcjob-jobname,
        lv_dias  TYPE tbtcstrt-prddays,
        lv_qtd   TYPE i,
        lv_data  TYPE c LENGTH 10,
        lv_hora  TYPE c LENGTH 5,
        lv_per   TYPE c LENGTH 10.

  FIELD-SYMBOLS <ls_par> TYPE rsparams.

  "--- Validacoes -----------------------------------------------------
  IF p_jname IS INITIAL.
    MESSAGE 'Informe o nome do job.' TYPE 'E'.
  ENDIF.
  lv_name = p_jname.

  " O job existe para entregar o e-mail: sem destinatario ele so geraria
  " spool, e ninguem receberia o check list.
  DESCRIBE TABLE s_dest LINES lv_qtd.
  IF lv_qtd = 0.
    MESSAGE 'Informe ao menos um destinatario de e-mail antes de agendar.' TYPE 'E'.
  ENDIF.

  IF p_jdias < 1.
    MESSAGE 'Periodicidade minima: 1 dia.' TYPE 'E'.
  ENDIF.

  " Data/hora no passado faria o JOB_CLOSE recusar (ou disparar na hora).
  IF p_jdate < sy-datum
     OR ( p_jdate = sy-datum AND p_jtime <= sy-uzeit ).
    MESSAGE 'Data/hora da 1a execucao no passado. Sugestao: amanha as 06:00.' TYPE 'E'.
  ENDIF.

  " Reagendar sem parar antes criaria dois jobs periodicos com o mesmo
  " nome - e o time receberia o e-mail em duplicidade todo dia.
  SELECT COUNT(*) FROM tbtco INTO lv_qtd
    WHERE jobname = lv_name
      AND status  IN ('P','S','R','Y').
  IF lv_qtd > 0.
    MESSAGE 'Ja existe job com esse nome agendado/ativo. Use "Parar job diario" antes de reagendar.' TYPE 'E'.
  ENDIF.

  "--- Selecao atual da tela ------------------------------------------
  " Dispensa variante: a selecao que esta na tela e repassada inteira
  " para o step do job.
  CALL FUNCTION 'RS_REFRESH_FROM_SELECTOPTIONS'
    EXPORTING
      curr_report     = sy-repid
    TABLES
      selection_table = lt_par
    EXCEPTIONS
      not_found       = 1
      no_report       = 2
      OTHERS          = 3.
  IF sy-subrc <> 0.
    MESSAGE 'Nao foi possivel ler a selecao atual da tela.' TYPE 'E'.
  ENDIF.

  " No job o e-mail e sempre ligado (e a entrega do check list) e o ALV
  " desligado (background nao tem SAPGUI; a lista classica vai ao spool).
  LOOP AT lt_par ASSIGNING <ls_par>.
    CASE <ls_par>-selname.
      WHEN 'P_EMAIL'.
        <ls_par>-low = 'X'.
      WHEN 'P_ALV'.
        CLEAR <ls_par>-low.
    ENDCASE.
  ENDLOOP.

  " Campos maiores que os 45 caracteres da RSPARAMS saem da tabela e vao
  " explicitos no SUBMIT (abaixo): assim nao ha valor truncado nem risco
  " de a tabela e a atribuicao explicita concorrerem entre si.
  DELETE lt_par WHERE selname = 'S_DEST'
                   OR selname = 'P_REME'
                   OR selname = 'P_ASSUN'
                   OR selname = 'P_CMDPAR'.

  "--- Criacao do job -------------------------------------------------
  CALL FUNCTION 'JOB_OPEN'
    EXPORTING
      jobname          = lv_name
      jobclass         = p_jclas
    IMPORTING
      jobcount         = lv_count
    EXCEPTIONS
      cant_create_job  = 1
      invalid_job_data = 2
      jobname_missing  = 3
      OTHERS           = 4.
  IF sy-subrc <> 0.
    MESSAGE 'Nao foi possivel criar o job (JOB_OPEN).' TYPE 'E'.
  ENDIF.

  " LOW/HIGH da RSPARAMS tem 45 caracteres: destinatarios (60), remetente
  " (60), assunto (50) e parametros do comando externo (60) seriam
  " truncados em silencio - por isso vao explicitos depois da tabela de
  " selecao (as atribuicoes WITH prevalecem sobre a SELECTION-TABLE).
  SUBMIT (sy-repid)
    WITH SELECTION-TABLE lt_par
    WITH s_dest   IN s_dest[]
    WITH p_reme   = p_reme
    WITH p_assun  = p_assun
    WITH p_cmdpar = p_cmdpar
    USER sy-uname
    VIA JOB lv_name NUMBER lv_count
    AND RETURN.

  " prddays = repeticao em dias: com 1 o job fica permanente, gerando o
  " proximo agendamento a cada execucao (nao precisa reagendar).
  lv_dias = p_jdias.

  CALL FUNCTION 'JOB_CLOSE'
    EXPORTING
      jobcount             = lv_count
      jobname              = lv_name
      sdlstrtdt            = p_jdate
      sdlstrttm            = p_jtime
      prddays              = lv_dias
    EXCEPTIONS
      cant_start_immediate = 1
      invalid_startdate    = 2
      jobname_missing      = 3
      job_close_failed     = 4
      job_nosteps          = 5
      job_notex            = 6
      lock_failed          = 7
      OTHERS               = 8.
  IF sy-subrc <> 0.
    MESSAGE 'Falha ao agendar o job (JOB_CLOSE). Verifique na SM37.' TYPE 'E'.
  ENDIF.

  WRITE p_jdate TO lv_data DD/MM/YYYY.
  CONCATENATE p_jtime(2) ':' p_jtime+2(2) INTO lv_hora.
  lv_per = p_jdias.
  CONDENSE lv_per.

  CLEAR gv_msg.
  CONCATENATE 'Job' lv_name 'agendado para' lv_data 'as' lv_hora
              '- repete a cada' lv_per 'dia(s).'
         INTO gv_msg SEPARATED BY space.
  MESSAGE gv_msg TYPE 'S'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Parar: cancela a execucao ativa e remove os agendamentos futuros
*&---------------------------------------------------------------------*
FORM f_job_parar.

  DATA: lt_job  TYPE TABLE OF tbtco,
        ls_job  TYPE tbtco,
        lv_name TYPE tbtcjob-jobname,
        lv_abo  TYPE i,
        lv_del  TYPE i,
        lv_ca   TYPE c LENGTH 10,
        lv_cd   TYPE c LENGTH 10.

  IF p_jname IS INITIAL.
    MESSAGE 'Informe o nome do job.' TYPE 'E'.
  ENDIF.
  lv_name = p_jname.

  " P=agendado, S=liberado, Y=pronto, R=ativo. Execucoes ja concluidas
  " (F) ou canceladas (A) ficam na SM37 como historico e nao sao tocadas.
  SELECT * FROM tbtco INTO TABLE lt_job
    WHERE jobname = lv_name
      AND status  IN ('P','S','R','Y').

  IF lt_job IS INITIAL.
    MESSAGE 'Nenhum job agendado ou ativo com esse nome.' TYPE 'S'.
    EXIT.
  ENDIF.

  LOOP AT lt_job INTO ls_job.

    IF ls_job-status = 'R'.
      " Execucao em andamento: interrompe. O agendamento sucessor (criado
      " no inicio da execucao) e removido nas demais linhas deste loop.
      CALL FUNCTION 'BP_JOB_ABORT'
        EXPORTING
          jobcount = ls_job-jobcount
          jobname  = ls_job-jobname
        EXCEPTIONS
          OTHERS   = 1.
      IF sy-subrc = 0.
        lv_abo = lv_abo + 1.
      ENDIF.

    ELSE.
      CALL FUNCTION 'BP_JOB_DELETE'
        EXPORTING
          jobcount = ls_job-jobcount
          jobname  = ls_job-jobname
        EXCEPTIONS
          OTHERS   = 1.
      IF sy-subrc = 0.
        lv_del = lv_del + 1.
      ENDIF.
    ENDIF.

  ENDLOOP.

  lv_ca = lv_abo.
  CONDENSE lv_ca.
  lv_cd = lv_del.
  CONDENSE lv_cd.

  CLEAR gv_msg.
  IF lv_abo = 0 AND lv_del = 0.
    CONCATENATE 'Nada foi removido - verifique autorizacao de job (SM37) para'
                lv_name INTO gv_msg SEPARATED BY space.
    MESSAGE gv_msg TYPE 'E'.
  ENDIF.

  CONCATENATE 'Job' lv_name 'parado:' lv_ca 'execucao(oes) interrompida(s) e'
              lv_cd 'agendamento(s) removido(s).'
         INTO gv_msg SEPARATED BY space.
  MESSAGE gv_msg TYPE 'S'.

ENDFORM.

*&---------------------------------------------------------------------*
*& Situacao: execucoes e agendamentos do job (visao resumida da SM37)
*&---------------------------------------------------------------------*
FORM f_job_situacao.

  DATA: lt_job  TYPE TABLE OF tbtco,
        ls_job  TYPE tbtco,
        lt_sit  TYPE TABLE OF ty_job,
        ls_sit  TYPE ty_job,
        lv_name TYPE tbtcjob-jobname,
        lv_prd  TYPE i,
        lv_num  TYPE c LENGTH 10,
        lo_alv  TYPE REF TO cl_salv_table,
        lo_cols TYPE REF TO cl_salv_columns_table,
        lo_disp TYPE REF TO cl_salv_display_settings,
        lv_head TYPE lvc_title,
        lv_aux  TYPE string,
        lx      TYPE REF TO cx_root.

  IF p_jname IS INITIAL.
    MESSAGE 'Informe o nome do job.' TYPE 'E'.
  ENDIF.
  lv_name = p_jname.

  " Ultimas 50 ocorrencias (agendadas e ja executadas), da mais recente
  " para a mais antiga.
  SELECT * FROM tbtco INTO TABLE lt_job UP TO 50 ROWS
    WHERE jobname = lv_name
    ORDER BY sdlstrtdt DESCENDING sdlstrttm DESCENDING.

  IF lt_job IS INITIAL.
    CLEAR gv_msg.
    CONCATENATE 'Nenhum job' lv_name 'encontrado na SM37.'
           INTO gv_msg SEPARATED BY space.
    MESSAGE gv_msg TYPE 'S'.
    EXIT.
  ENDIF.

  LOOP AT lt_job INTO ls_job.
    CLEAR ls_sit.
    ls_sit-jobcount = ls_job-jobcount.
    PERFORM f_job_stat_txt USING ls_job-status CHANGING ls_sit-situacao.
    ls_sit-sdldata = ls_job-sdlstrtdt.
    ls_sit-sdlhora = ls_job-sdlstrttm.
    ls_sit-exedata = ls_job-strtdate.
    ls_sit-exehora = ls_job-strttime.
    ls_sit-usuario = ls_job-sdluname.

    IF ls_job-prddays > 0.
      " Passa por inteiro: PRDDAYS e numerico com zeros a esquerda e
      " sairia como "001 dia(s)" na conversao direta para caractere.
      lv_prd = ls_job-prddays.
      lv_num = lv_prd.
      CONDENSE lv_num.
      CONCATENATE 'A cada' lv_num 'dia(s)' INTO ls_sit-periodo
             SEPARATED BY space.
    ELSE.
      ls_sit-periodo = 'Execucao unica'.
    ENDIF.

    APPEND ls_sit TO lt_sit.
  ENDLOOP.

  TRY.
      cl_salv_table=>factory(
        IMPORTING r_salv_table = lo_alv
        CHANGING  t_table      = lt_sit ).

      lo_cols = lo_alv->get_columns( ).
      lo_cols->set_optimize( abap_true ).

      PERFORM f_col USING lo_cols 'JOBCOUNT' 'Nr.job'   'Nr. do job' 'Numero do job'.
      PERFORM f_col USING lo_cols 'SITUACAO' 'Situacao' 'Situacao'   'Situacao'.
      PERFORM f_col USING lo_cols 'SDLDATA'  'Dt.plan'  'Dt.planej.' 'Data planejada'.
      PERFORM f_col USING lo_cols 'SDLHORA'  'Hr.plan'  'Hr.planej.' 'Hora planejada'.
      PERFORM f_col USING lo_cols 'EXEDATA'  'Dt.exec'  'Dt.execuc.' 'Data da execucao'.
      PERFORM f_col USING lo_cols 'EXEHORA'  'Hr.exec'  'Hr.execuc.' 'Hora da execucao'.
      PERFORM f_col USING lo_cols 'PERIODO'  'Period.'  'Periodicid.' 'Periodicidade'.
      PERFORM f_col USING lo_cols 'USUARIO'  'Usuario'  'Usuario'    'Usuario do job'.

      CONCATENATE 'Job' lv_name '- situacao na SM37'
             INTO lv_aux SEPARATED BY space.
      lv_head = lv_aux.
      lo_disp = lo_alv->get_display_settings( ).
      lo_disp->set_list_header( lv_head ).

      lo_alv->set_screen_popup( start_column = 5
                                end_column   = 120
                                start_line   = 3
                                end_line     = 22 ).
      lo_alv->display( ).

    CATCH cx_root INTO lx.
      gv_msg = lx->get_text( ).
      MESSAGE gv_msg TYPE 'I'.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& Status do job (TBTCO-STATUS) por extenso
*&---------------------------------------------------------------------*
FORM f_job_stat_txt USING    iv_st TYPE any
                    CHANGING cv_tx TYPE any.

  CASE iv_st.
    WHEN 'P'. cv_tx = 'Agendado'.
    WHEN 'S'. cv_tx = 'Liberado'.
    WHEN 'Y'. cv_tx = 'Pronto'.
    WHEN 'R'. cv_tx = 'Ativo (executando)'.
    WHEN 'F'. cv_tx = 'Concluido'.
    WHEN 'A'. cv_tx = 'Cancelado'.
    WHEN 'X'. cv_tx = 'Interrompido'.
    WHEN OTHERS. cv_tx = iv_st.
  ENDCASE.

ENDFORM.
