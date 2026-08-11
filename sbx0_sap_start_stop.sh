#!/bin/sh
# ==============================================================================
#  sbx0_sap_start_stop.sh
#  Start / Stop ordenado dos sistemas SAP do host sbx0
# ------------------------------------------------------------------------------
#  Layout descoberto neste host (saphostctrl -function ListInstances +
#  sapcontrol -function GetSystemInstanceList + DEFAULT.PFL):
#
#    H10 / instancia 10 .... BANCO HANA (dbms/type = hdb, dbs/hdb/dbname = H10)
#    DEV / instancia 30 .... ASCS  (MESSAGESERVER|ENQUE, startPriority 1)
#    DEV / instancia 20 .... App Server ABAP (ABAP|GATEWAY|ICMAN|IGS, priority 3)
#    GWD / instancia 50 .... Gateway / Web Dispatcher (sobe por ultimo)
#
#  A ordem existe por dependencia real:
#    - o ABAP nao conecta sem o HANA no ar;
#    - o app server registra-se no message server/enqueue do ASCS, entao o ASCS
#      precisa estar ativo antes (e por isso que o startPriority do ASCS e 1 e o
#      do app server e 3 - o proprio SAP declara essa ordem);
#    - o GWD, sendo front-end, so faz sentido depois que os backends respondem,
#      senao ele marca os destinos como indisponiveis no start.
#  Para parar, inverte-se tudo: front-end -> app server -> ASCS -> banco.
# ------------------------------------------------------------------------------
#  Uso:  ./sbx0_sap_start_stop.sh start
#        ./sbx0_sap_start_stop.sh stop
#        ./sbx0_sap_start_stop.sh status
#  Executar como root.
# ==============================================================================

set -u

# ------------------------------------------------------------------------------
# Parametros do host. Se algum numero de instancia mudar, so mexe aqui.
# ------------------------------------------------------------------------------
HDB_SID="H10";  HDB_NR="10";  HDB_ADM="h10adm"   # banco HANA
DEV_SID="DEV";  ASCS_NR="30"; APP_NR="20";  DEV_ADM="devadm"
GWD_SID="GWD";  GWD_NR="50";  GWD_ADM="gwdadm"

SAPCTRL="/usr/sap/hostctrl/exe/sapcontrol"

# Timeout (segundos) e intervalo de polling do WaitforStarted/WaitforStopped.
# 600/10 = espera ate 10 min, checando a cada 10s. Aumente se o HANA for grande.
WAIT_TIMEOUT="600"
WAIT_INTERVAL="10"

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

log() {
  # Carimbo de hora em cada linha - facilita achar no log qual etapa demorou.
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

# Roda um comando como o <sid>adm do sistema.
# Motivo: o sapstartsrv roda sob o usuario da instancia; chamar sapcontrol como
# root funciona em muitas instalacoes, mas su - <sid>adm e o caminho suportado
# e evita problema de autorizacao/ambiente (LD_LIBRARY_PATH, DIR_LIBRARY etc).
as_sidadm() {
  _user="$1"; shift
  su - "$_user" -c "$*"
}

# Start de uma instancia: garante o sapstartsrv no ar e depois sobe a instancia,
# bloqueando ate ela ficar GREEN (ou estourar o timeout).
start_instance() {
  _adm="$1"; _sid="$2"; _nr="$3"; _label="$4"
  log ">> Iniciando $_label ($_sid / instancia $_nr)"

  # StartService sobe apenas o sapstartsrv (o "servico de controle"). Sem ele o
  # Start nao tem com quem falar. E idempotente: se ja estiver no ar, nao faz mal.
  as_sidadm "$_adm" "$SAPCTRL -nr $_nr -function StartService $_sid"

  # Start dispara a subida da instancia e retorna imediatamente (assincrono).
  as_sidadm "$_adm" "$SAPCTRL -nr $_nr -function Start"

  # Por isso o WaitforStarted: e ele que bloqueia ate todos os processos da
  # instancia ficarem GREEN. Sem esse wait, a proxima etapa comecaria cedo demais
  # (ex.: app server tentando registrar num ASCS que ainda esta subindo).
  as_sidadm "$_adm" \
    "$SAPCTRL -nr $_nr -function WaitforStarted $WAIT_TIMEOUT $WAIT_INTERVAL"

  if [ $? -ne 0 ]; then
    log "!! FALHA ao subir $_label. Abortando antes de prosseguir."
    log "!! Verifique: /usr/sap/$_sid/*$_nr/work/  (dev_disp, dev_ms, std*.out)"
    exit 1
  fi
  log "<< $_label no ar."
}

# Stop de uma instancia, bloqueando ate ela ficar GRAY.
stop_instance() {
  _adm="$1"; _sid="$2"; _nr="$3"; _label="$4"
  log ">> Parando $_label ($_sid / instancia $_nr)"

  as_sidadm "$_adm" "$SAPCTRL -nr $_nr -function Stop"

  # WaitforStopped garante que a instancia realmente encerrou antes de derrubar
  # a camada de baixo. Derrubar o banco com work process ativo gera short dumps
  # e, no pior caso, update terminated / inconsistencia em documento.
  as_sidadm "$_adm" \
    "$SAPCTRL -nr $_nr -function WaitforStopped $WAIT_TIMEOUT $WAIT_INTERVAL"

  log "<< $_label parado."
}

# ------------------------------------------------------------------------------
# START - de baixo para cima
# ------------------------------------------------------------------------------
do_start() {
  log "=== START dos sistemas SAP do host sbx0 ==="

  # 1) BANCO HANA. Tudo depende dele; nada sobe antes.
  #    HDB start e o wrapper oficial do HANA (sobe nameserver, indexserver,
  #    compileserver, xsengine...). Bloqueante por natureza.
  log ">> Iniciando banco HANA $HDB_SID (instancia $HDB_NR)"
  as_sidadm "$HDB_ADM" "HDB start"
  if [ $? -ne 0 ]; then
    log "!! HANA nao subiu. Nenhum ABAP sera iniciado. Veja o trace em"
    log "!! /usr/sap/$HDB_SID/HDB$HDB_NR/\$(hostname)/trace/"
    exit 1
  fi
  log "<< HANA $HDB_SID no ar."

  # 2) ASCS do DEV - message server + enqueue. Tem de estar ativo antes do
  #    app server, que se registra nele durante o start.
  start_instance "$DEV_ADM" "$DEV_SID" "$ASCS_NR" "ASCS DEV"

  # 3) Application server ABAP do DEV - work processes, dispatcher, gateway, ICM.
  start_instance "$DEV_ADM" "$DEV_SID" "$APP_NR" "App Server DEV"

  # 4) GWD por ultimo - sendo gateway/web dispatcher, so deve subir com os
  #    backends ja respondendo, senao registra destino indisponivel.
  start_instance "$GWD_ADM" "$GWD_SID" "$GWD_NR" "GWD"

  log "=== START concluido ==="
  do_status
}

# ------------------------------------------------------------------------------
# STOP - de cima para baixo (ordem exatamente inversa do start)
# ------------------------------------------------------------------------------
do_stop() {
  log "=== STOP dos sistemas SAP do host sbx0 ==="

  stop_instance "$GWD_ADM" "$GWD_SID" "$GWD_NR"  "GWD"
  stop_instance "$DEV_ADM" "$DEV_SID" "$APP_NR"  "App Server DEV"
  stop_instance "$DEV_ADM" "$DEV_SID" "$ASCS_NR" "ASCS DEV"

  # Banco por ultimo - so depois que nenhum ABAP esta mais conectado.
  log ">> Parando banco HANA $HDB_SID"
  as_sidadm "$HDB_ADM" "HDB stop"
  log "<< HANA $HDB_SID parado."

  log "=== STOP concluido ==="
}

# ------------------------------------------------------------------------------
# STATUS - visao rapida do host
# ------------------------------------------------------------------------------
do_status() {
  log "=== STATUS ==="

  # ListInstances mostra todas as instancias registradas no host agent.
  /usr/sap/hostctrl/exe/saphostctrl -function ListInstances

  # GetSystemInstanceList por SID traz a coluna dispstatus:
  #   GREEN = no ar | YELLOW = subindo/parcial | GRAY = parado | RED = erro
  for _pair in "$DEV_ADM:$ASCS_NR" "$GWD_ADM:$GWD_NR"; do
    _adm=$(echo "$_pair" | cut -d: -f1)
    _nr=$(echo  "$_pair" | cut -d: -f2)
    as_sidadm "$_adm" "$SAPCTRL -nr $_nr -function GetSystemInstanceList"
  done

  # Processos do HANA (nameserver/indexserver) - confirma o banco de fato ativo.
  as_sidadm "$HDB_ADM" "sapcontrol -nr $HDB_NR -function GetProcessList"
}

# ------------------------------------------------------------------------------
# Dispatcher de argumentos
# ------------------------------------------------------------------------------
case "${1:-}" in
  start)  do_start  ;;
  stop)   do_stop   ;;
  status) do_status ;;
  *)
    echo "Uso: $0 {start|stop|status}"
    echo ""
    echo "  start  - HANA H10 -> ASCS DEV(30) -> App DEV(20) -> GWD(50)"
    echo "  stop   - GWD(50) -> App DEV(20) -> ASCS DEV(30) -> HANA H10"
    echo "  status - lista instancias e dispstatus de cada uma"
    exit 1
    ;;
esac
