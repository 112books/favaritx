# Glossari: tipus de registre DNS

Quan mires l'activitat de Favàritx surten lletres com `A`, `AAAA`, `HTTPS` o
`SVCB`. Aquesta és la llegenda. Surt del mateix lloc que el codi fa servir per
escriure el nom del tipus (`RecordType.all` a `FavaritxCore`), així que no pot
quedar desfasada.

## Com decideix què bloqueja

Favàritx **no bloqueja per tipus de registre: bloqueja per nom**.

1. Es normalitza el nom consultat (minúscules, sense el punt final).
2. Si el nom **o qualsevol domini pare** és a la llista blanca (`allowlist`), passa.
3. Si el nom o qualsevol pare és a la llista d'escombraries, es respon **NXDOMAIN**
   — i això val per a **tots** els tipus: `A`, `AAAA`, `HTTPS`, `TXT`, el que sigui.
4. Si no, es respon amb la memòria cau o es reenvia al servidor DoH.

D'aquí surten dues conseqüències que val la pena tenir clares:

- **No hi ha camí alternatiu per tipus.** Com que el que cau és el nom, un navegador
  no pot esquivar-ho demanant `HTTPS` en lloc de `A`. Això és el que fa que el filtre
  serveixi de debò i no sigui cosmètic.
- **El pare mana.** Si `example.com` és a la llista, `ads.example.com` també cau, i
  no cal tenir totes les combinacions a la llista. A l'inrevés no: bloquejar
  `ads.example.com` no toca `example.com`.

L'única excepció és el **servidor DNS xifrat de Favàritx mateix**: el motor en resol
el nom abans de robar el DNS del sistema i després se'l contesta tot sol, perquè si no
entraria en un bucle. Per a aquest nom, `A` i `AAAA` es responen amb les adreces
conegudes i la resta amb `SERVFAIL`.

## Els tipus que et trobaràs

| Codi | Nom | Què és | Per què importa aquí |
|---|---|---|---|
| 1 | `A` | Adreça IPv4: on s'ha de connectar. | És el que demana gairebé tot a l'inici. |
| 28 | `AAAA` | Adreça IPv6. | Es demana sempre, encara que la xarxa no tingui IPv6: per això no n'hi ha prou de filtrar la `A`. |
| 5 | `CNAME` | Àlies: aquest nom és un altre nom. | El que compta és el nom final, i per això es mira el sufix sencer. |
| 64 | `SVCB` | Paràmetres de servei: port, hints d'adreça, claus de xifrat. | Pot portar `ipv4hint`/`ipv6hint`: si només es filtrés la `A`, per aquí s'escaparia l'adreça. Com que es bloqueja el nom, cau igual. |
| 65 | `HTTPS` | Com `SVCB`, però per a HTTP i HTTPS. | Els navegadors el demanen abans de connectar; pot dur ECH i hints d'adreça. |
| 15 | `MX` | Servidor de correu del domini. | Si el nom està bloquejat, el correu d'aquell domini també deixa de resoldre's. |
| 16 | `TXT` | Text lliure: SPF, DKIM, verificacions de domini. | Els filtres de xarxa no l'han de tocar mai. |
| 2 | `NS` | Servidors de noms que porten la zona. | — |
| 6 | `SOA` | Capçalera de la zona: número de sèrie i responsables. | — |
| 12 | `PTR` | Resolució inversa: d'adreça a nom. | És el que fa que un registre ensenyi noms en lloc d'IPs. |
| 33 | `SRV` | Servei, protocol, port i destí (SIP, Kerberos, impressores…). | — |
| 35 | `NAPTR` | Reescriptura de noms per a serveis. | — |
| 43 | `DS` | Empremta de la clau DNSSEC de la zona. | — |
| 48 | `DNSKEY` | Clau pública de DNSSEC. | — |
| 52 | `TLSA` | Empremta del certificat d'un servei (DANE). | — |
| 256 | `URI` | Una adreça de servei dins el DNS. | — |
| 257 | `CAA` | Quines autoritats poden emetre certificats per a aquest domini. | Protegeix el domini de certificats no volguts. |
| 255 | `ANY` | Demana tots els registres de cop. | Poc habitual, i molts resolutors el refusen. |

Un `T` seguit d'un número (`T99`, per exemple) vol dir que el tipus existeix però
Favàritx no en té cap explicació: no l'afecta, perquè el filtre va pel nom.
