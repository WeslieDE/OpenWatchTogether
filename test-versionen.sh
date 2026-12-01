#!/usr/bin/env bash
# Prueft, dass im gebauten Image wirklich die Laufzeiten stecken, die das
# Dockerfile vorgibt. Ohne so eine Wache faellt ein Image unbemerkt zurueck:
# eine APT-Quelle, die auf einen alten Zweig zeigt, baut klaglos durch, und
# erst Monate spaeter faellt auf, dass dort noch eine Version ohne Pflege
# laeuft. "docker" laesst sich wie in test.sh 1:1 durch "podman" ersetzen.
#
#   ./test-versionen.sh            # baut das Image und prueft es
#   ./test-versionen.sh --image X  # prueft ein bereits gebautes Image
#   ./test-versionen.sh --selbsttest   # prueft nur den Vergleich, ohne Docker
set -euo pipefail

# Mindeststaende. Node 20.x ist Ende seiner Lebenszeit, deshalb 22.
MIN_NODE=22.23.4
MIN_PHP=8.5.13
# Die in Node eingebaute Brotli-Kopie wird bewusst NICHT gegen eine
# Untergrenze geprueft: Node pflegt seine Kopie, ohne die Versionsnummer
# anzuheben (22.23.5 meldet dieselbe 1.1.0 wie 20.20.2). Eine Schwelle waere
# hier also immer rot, obwohl das Image in Ordnung ist. Der Wert wird nur
# ausgegeben, damit man ihn beim Nachsehen zur Hand hat.

IMAGE=weslie/watchtogether
DOCKER=${DOCKER:-docker}

# Vergleicht zwei Versionen punktweise. Gibt 0 zurueck, wenn $1 >= $2 ist.
# Kein sort -V: das sortiert "1.2.10" und "1.2.9" zwar richtig, haengt aber
# an der Ausgabe eines fremden Werkzeugs, und genau die wollen wir pruefen.
mindestens() {
  local ist=$1 soll=$2 a b
  local -a i s
  IFS=. read -r -a i <<<"${ist%%-*}"
  IFS=. read -r -a s <<<"${soll%%-*}"
  for n in 0 1 2; do
    a=${i[n]:-0}; b=${s[n]:-0}
    a=${a//[!0-9]/}; b=${b//[!0-9]/}
    (( 10#${a:-0} > 10#${b:-0} )) && return 0
    (( 10#${a:-0} < 10#${b:-0} )) && return 1
  done
  return 0
}

pruefe() {
  local was=$1 ist=$2 soll=$3
  if [ -z "$ist" ]; then
    echo "FEHLER: $was - keine Version ermittelbar" >&2
    return 1
  fi
  if mindestens "$ist" "$soll"; then
    echo "ok:     $was $ist (mindestens $soll)"
    return 0
  fi
  echo "FEHLER: $was $ist liegt unter der Mindestversion $soll" >&2
  return 1
}

# Der Vergleich selbst ist die einzige eigene Logik hier, also wird er auch
# geprueft - und zwar ohne Docker, damit das ueberall laeuft.
selbsttest() {
  local fehler=0
  probe() {
    local ist=$1 soll=$2 erwartet=$3
    if mindestens "$ist" "$soll"; then ergebnis=ja; else ergebnis=nein; fi
    if [ "$ergebnis" = "$erwartet" ]; then
      echo "ok:     $ist >= $soll -> $ergebnis"
    else
      echo "FEHLER: $ist >= $soll -> $ergebnis, erwartet $erwartet" >&2
      fehler=1
    fi
  }
  probe 22.23.5 22.23.4 ja
  probe 22.23.4 22.23.4 ja
  probe 22.23.3 22.23.4 nein
  probe 20.20.2 22.23.4 nein
  probe 24.0.0  22.23.4 ja
  probe 22.24.0 22.23.4 ja
  probe 1.2.10  1.2.9   ja      # nicht alphabetisch vergleichen
  probe 1.2.1   1.2.1   ja
  probe 8.5.13  8.5.13  ja
  probe 8.5.12  8.5.13  nein
  probe 8.6.0   8.5.13  ja
  probe 22      22.23.4 nein    # fehlende Stellen zaehlen als 0
  probe 23      22.23.4 ja
  probe 22.23.4-1nodesource1 22.23.4 ja   # Paket-Suffix ignorieren
  [ "$fehler" = 0 ] && echo "Selbsttest: alles gruen" || echo "Selbsttest: fehlgeschlagen" >&2
  return "$fehler"
}

bauen=ja
while [ $# -gt 0 ]; do
  case $1 in
    --selbsttest) selbsttest; exit $? ;;
    --image) IMAGE=$2; bauen=nein; shift 2 ;;
    *) echo "unbekanntes Argument: $1" >&2; exit 2 ;;
  esac
done

[ "$bauen" = ja ] && $DOCKER build -t "$IMAGE" .

# Einmal starten, dreimal fragen - ein Containerstart je Abfrage waere
# langsamer und koennte theoretisch unterschiedliche Schichten erwischen.
node_ist=$($DOCKER run --rm --entrypoint node "$IMAGE" --version | tr -d 'v')
php_ist=$($DOCKER run --rm --entrypoint php "$IMAGE" -r 'echo PHP_VERSION;')
brotli_ist=$($DOCKER run --rm --entrypoint node "$IMAGE" -p 'process.versions.brotli')

fehler=0
pruefe "Node.js" "$node_ist" "$MIN_NODE" || fehler=1
pruefe "PHP" "$php_ist" "$MIN_PHP" || fehler=1
echo "Hinweis: Brotli in Node meldet $brotli_ist (siehe Kommentar oben)"

if [ "$fehler" != 0 ]; then
  echo "Mindestens eine Laufzeit im Image ist aelter als vorgesehen." >&2
  exit 1
fi
echo "Alle Laufzeiten im Image entsprechen den Vorgaben."
