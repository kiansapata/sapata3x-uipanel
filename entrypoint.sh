#!/bin/sh
# SAPATA 3x-ui entrypoint for Railway: seed DB on first start, run x-ui + caddy on $PORT
set -eu
DB=/etc/x-ui/x-ui.db
export XUI_DB_FOLDER=/etc/x-ui
mkdir -p /etc/x-ui
PORT="${PORT:-8080}"
DOMAIN="${RAILWAY_PUBLIC_DOMAIN:-localhost}"
U="${XUI_USERNAME:-admin}"
P="${XUI_PASSWORD:-admin}"

q() { sqlite3 "$DB" "$1"; }
set_kv() { # key value (value already SQL-escaped)
  if [ "$(q "SELECT COUNT(*) FROM settings WHERE key='$1';")" = "0" ]; then
    q "INSERT INTO settings(key,value) VALUES('$1','$2');"
  else
    q "UPDATE settings SET value='$2' WHERE key='$1';"
  fi
}

FIRST=0
[ -f "$DB" ] || FIRST=1
/app/x-ui migrate >/dev/null 2>&1 || true   # creates schema + default user

# Always: panel/sub listen locally behind caddy; sub URL follows Railway domain
/app/x-ui setting -port 2053 -listenIP 127.0.0.1 -webBasePath / >/dev/null
set_kv subEnable true
set_kv subListen 127.0.0.1
set_kv subPort 2096
set_kv subPath /sub/
set_kv subURI "https://$DOMAIN/sub/"
set_kv subJsonURI "https://$DOMAIN/json/"
set_kv subClashURI "https://$DOMAIN/clash/"
set_kv subDomain "$DOMAIN"

if [ "$FIRST" = "1" ] || [ -n "${XUI_USERNAME:-}${XUI_PASSWORD:-}" ]; then
  /app/x-ui setting -username "$U" -password "$P" >/dev/null
fi

if [ "$(q "SELECT COUNT(*) FROM inbounds WHERE tag IN ('inbound-sapata-ws','inbound-sapata-xhttp','inbound-jinx-ws','inbound-jinx-xhttp');")" = "0" ]; then
  UUID=$(cat /proc/sys/kernel/random/uuid)
  SUBID=$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n' | cut -c1-16)
  NOW=$(($(date +%s) * 1000))
  CL() { printf '{"id":"%s","flow":"","email":"%s","limitIp":0,"totalGB":0,"expiryTime":0,"enable":true,"tgId":0,"subId":"%s","comment":"SAPATA","reset":0,"created_at":%s,"updated_at":%s}' "$UUID" "$1" "$SUBID" "$NOW" "$NOW"; }
  EXT="[{\"forceTls\":\"tls\",\"dest\":\"$DOMAIN\",\"port\":443,\"remark\":\"\"}]"
  SNIFF='{"enabled":true,"destOverride":["http","tls","quic"],"metadataOnly":false,"routeOnly":true}'
  SOCK='"sockopt":{"tcpFastOpen":true,"tcpNoDelay":true}'
  WS="{\"network\":\"ws\",\"security\":\"none\",\"externalProxy\":$EXT,\"wsSettings\":{\"acceptProxyProtocol\":false,\"path\":\"/sapata\",\"host\":\"\",\"headers\":{},\"heartbeatPeriod\":30},$SOCK}"
  XH="{\"network\":\"xhttp\",\"security\":\"none\",\"externalProxy\":$EXT,\"xhttpSettings\":{\"path\":\"/sapata-x\",\"host\":\"\",\"headers\":{},\"mode\":\"auto\",\"noSSEHeader\":false,\"xPaddingBytes\":\"100-1000\",\"scMaxEachPostBytes\":\"1000000\",\"scMaxBufferedPosts\":30},$SOCK}"
  ins() { # port remark tag stream email
    q "INSERT INTO inbounds(user_id,up,down,total,all_time,remark,enable,expiry_time,traffic_reset,last_traffic_reset_time,listen,port,protocol,settings,stream_settings,tag,sniffing)
       VALUES(1,0,0,0,0,'$2',1,0,'never',0,'127.0.0.1',$1,'vless','{\"clients\":[$(CL "$5")],\"decryption\":\"none\",\"fallbacks\":[]}','$4','$3','$SNIFF');"
    IID=$(q "SELECT id FROM inbounds WHERE tag='$3';")
    q "INSERT INTO client_traffics(inbound_id,enable,email,up,down,all_time,expiry_time,total,reset,last_online) VALUES($IID,1,'$5',0,0,0,0,0,0,0);"
  }
  ins 10001 'SAPATA' inbound-sapata-ws "$WS" sapata
  ins 10002 'SAPATA XHTTP' inbound-sapata-xhttp "$XH" sapata-x
  echo "$SUBID" > /etc/x-ui/sapata-subid
  echo "Seeded inbounds. UUID=$UUID SUBID=$SUBID"
fi

# Existing installs (seeded with the old names): rename remarks/comment only, paths keep working via Caddy
q "UPDATE inbounds SET remark='SAPATA' WHERE tag='inbound-jinx-ws' AND remark='@Super_Jinx';"
q "UPDATE inbounds SET remark='SAPATA XHTTP' WHERE tag='inbound-jinx-xhttp' AND remark='@Super_Jinx XHTTP';"
q "UPDATE inbounds SET settings=replace(settings,'\"comment\":\"Super Jinx\"','\"comment\":\"SAPATA\"') WHERE tag IN ('inbound-jinx-ws','inbound-jinx-xhttp');"

# Xray default template already uses loglevel warning, access none, freedom AsIs.

SUBID=$(cat /etc/x-ui/sapata-subid 2>/dev/null || cat /etc/x-ui/superjinx-subid 2>/dev/null || echo "?")
echo "==> Panel: https://$DOMAIN/   Sub: https://$DOMAIN/sub/$SUBID"

/app/x-ui &
XUI=$!
caddy run --config /etc/caddy/Caddyfile --adapter caddyfile &
CAD=$!
trap 'kill $XUI $CAD 2>/dev/null' TERM INT
wait -n 2>/dev/null || wait $XUI
kill $XUI $CAD 2>/dev/null || true
exit 1
