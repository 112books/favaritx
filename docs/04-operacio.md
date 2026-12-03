# Operació i diagnòstic

## Comandes del dia a dia

```bash
# estat del servei
launchctl print system/com.favaritx.dnsd | grep -E "state|pid"

# reiniciar el motor
sudo launchctl kickstart -k system/com.favaritx.dnsd

# registre
tail -f /usr/local/etc/favaritx/favaritx.log

# regles actives
sudo pfctl -a com.favaritx/filter -s rules
sudo pfctl -a com.favaritx/rdr -s nat

# taula d'endpoints tallats
sudo pfctl -a com.favaritx/filter -t favaritx_blocked -T show

# estat de pf
sudo pfctl -s info | head -3
```

## Diagnòstic per símptoma

### "El motor no respon" a l'app
1. `launchctl print system/com.favaritx.dnsd` → ha de dir `state = running`.
2. Si no hi és: `sudo launchctl bootstrap system /Library/LaunchDaemons/com.favaritx.dnsd.plist`.
3. Si falla amb *Input/output error*: revisa que `ProgramArguments` apunti a
   `/usr/local/libexec/favaritx/favaritx-dnsd` (`plutil -p`). Aquest error també
   apareix de manera transitòria; reintentar-ho sol resoldre'l.

### Un tall de xarxa just després de reinstal·lar
`reinstall.sh` i `install.sh` aturen el dimoni, restauren el DNS del sistema, el tornen a
capturar i recarreguen pf. Són uns segons en què la resolució de noms no és fiable, i
qualsevol cosa que depengui de la xarxa se'n ressent: una trucada, una reproducció per
AirPlay, una transferència llarga. **No és cap fallada**: és el preu de canviar el
resolutor del sistema. Si has de reinstal·lar, fes-ho quan no tinguis res en marxa.

A part, el pas 4 pot dir `Bootstrap failed: 5: Input/output error` en el primer intent:
launchd encara no ha acabat de deixar anar el servei anterior. L'instal·lador ho
reintenta fins a tres cops i normalment entra al segon; si els tres fallen, sí que hi ha
un problema (mira `ProgramArguments` amb `plutil -p`).

### En instal·lar, el Mac es queda sense xarxa
Dues causes conegudes, totes dues amb xarxa de seguretat:

| Causa | Com es veu | Què fa el sistema sol |
|---|---|---|
| bucle del DoH (el proxy no sap resoldre el seu propi servidor) | el motor respon a `dig @127.0.0.1` però el sistema no resol res | `install.sh` desfà el DNS i atura el servei; el vigilant posa la reserva als 3 min |
| mode estricte sense VPN | `killSwitch: true` i cap servei VPN connectat | es desarma a l'arrencar o als 5 min |

> **Què compta com a VPN.** No els túnels: `scutil --nc list`. iCloud Private Relay
també aixeca un `utun`, i si comptés, el mode estricte no es desarmaria mai i el que
quedaria permès seria el túnel d'Apple. Si penges d'una VPN que no surt a
`scutil --nc list` (una que aixequi el túnel a mà), el mode estricte es desarmarà sol
al cap de 5 minuts: és el preu de no confondre Private Relay amb una VPN.

Emergència, en aquest ordre:

```bash
sudo /usr/local/libexec/favaritx/favaritx-dnsd --restore-dns   # DNS com estava
sudo touch /usr/local/etc/favaritx/disable-killswitch          # desarma el mode estricte
sudo pfctl -a com.favaritx/filter -F rules                     # treu les regles
```

### No es resol cap nom
1. `dig +short @127.0.0.1 example.com`: si respon, el proxy és viu.
2. Si no respon, mira el log: pot ser que el port 53 estigui ocupat o que el
   dimoni no arrenqui.
3. Sortida d'emergència (deixa el sistema com estava):
   ```bash
   sudo /usr/local/libexec/favaritx/favaritx-dnsd --restore-dns
   sudo pfctl -a com.favaritx/rdr -F rules
   sudo pfctl -a com.favaritx/filter -F rules
   ```

### Es navega però no es bloqueja res
Comprova `enabled` a `settings.json`. En pausa, el DNS segueix passant pel proxy
però no s'aplica cap llista: sembla que funcioni tot i no filtrar-se res.

### Un domini legítim està bloquejat
```bash
curl -X POST -H "Authorization: Bearer $T" -H "Content-Type: application/json" \
     -d '{"domain":"example.com"}' http://127.0.0.1:8471/api/allow
```
o el botó **Permetre** del panell.

### La xarxa va lenta just després d'arrencar
El dimoni carrega 270.000 dominis; triga uns 2 segons. Durant aquest temps el
servei ja escolta i reenvia (sense filtrar), així que no hi ha tall.

## Salut del sistema

```bash
T=$(sudo cat /usr/local/etc/favaritx/api-token)
curl -s -H "Authorization: Bearer $T" http://127.0.0.1:8471/api/status \
 | python3 -c "import json,sys;d=json.load(sys.stdin);
print('habilitat', d['enabled'], 'regles', d['rules'], 'dnsLocal', d['dnsLocal']);
print('comptadors', d['counters'])"
```

Senyal d'alerta si `dnsLocal` és `false` (algú ha canviat el DNS a mà) o si
`pfHooked` és `false` (`/etc/pf.conf` ha perdut els anchors; torna a executar
`install.sh`).

## Còpies de seguretat

| Què | On |
|---|---|
| Configuració | `/usr/local/etc/favaritx/` sencer |
| DNS original | `dns-backup.json` |
| `pf.conf` original | `/etc/pf.conf.favaritx.bak` |

## Rotació del registre

`favaritx.log` es rota a `favaritx.log.1` en passar de 5 MB. A
`/var/log/com.favaritx.dnsd.log` només hi van les fallades d'arrencada (stderr de
`launchd`).

## Consum

- Memòria del dimoni: ~15 MB amb les llistes carregades.
- CPU: irrellevant en repòs; pics breus en recarregar llistes.
- `lsof` per a les connexions: només quan el panell les demana, amb caché de 2 s.
