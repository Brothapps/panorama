<p align="center"><img src="assets/icon.png" width="160" alt="Panorama"></p>
<h1 align="center">Panorama</h1>
<p align="center">El teu disc com un món que pots sobrevolar,<br>i tot el que cal per tenir el Mac net.</p>
<p align="center"><b>L'equivalent de CleanMyMac, però gratis, per sempre.</b></p>
<p align="center"><a href="README.md">English</a></p>

<p align="center"><a href="https://buy.stripe.com/eVq28qdPi7Mh9o56DX24000"><img src="assets/coffee.ca.svg" width="278" alt="Convida'ns a un cafè"></a></p>

<p align="center"><img src="assets/ca/flight.png" width="900" alt="Un cigne sobrevola carpetes dibuixades com a bombolles"></p>

App nativa per a Mac, de codi obert. Segueix l'idioma del Mac: català, castellà, anglès, francès, alemany o japonès, i anglès per a la resta. Al menú Idioma de l'app en pots triar un altre. Les imatges són de carpetes de prova.

## Què fa

<p align="center"><img src="assets/ca/map.png" width="760" alt="Mapa del disc, amb les carpetes grans com a esferes més grans i vermelles"></p>

- **Mapa del disc.** Cada fitxer és una esfera: com més ocupa, més gran i més vermella. Diu de quin projecte o app és. Arrossega per girar-lo com una bola; amb Maj o el botó dret, el mous.
- **Vol.** Sobrevola'l com un cigne i entra dins de qualsevol bombolla. Dins d'una carpeta hi suren els seus fitxers; dins d'un fitxer, una galàxia feta amb els seus bytes i la seva vista prèvia.
- **Neteja.** Memòries cau, registres, Xcode, brossa d'eines i models d'IA, papereres, adjunts del Mail, instal·ladors, restes d'apps, idiomes, codi Intel i còpies d'iPhone.
- **Fitxers.** Duplicats comprovats byte a byte, fotos semblants, grans, oblidats, baixades i còpies locals del núvol.
- **Pregunta a la IA.** Marca fitxers i pregunta què són i si els pots esborrar. Respon Claude o Codex amb el compte que ja tens al Mac; també pots triar Gemini, o Ollama, que funciona dins del mateix Mac. Només aconsella: no pot obrir ni esborrar res.
- **Apps.** Desinstal·la-les amb tot el que han deixat i busca actualitzacions.
- **Arrencada, privacitat, pestanyes, correu, manteniment i estat del Mac.**

No inclou antivirus.

<p align="center"><img src="assets/ca/inside.png" width="760" alt="A dins d'una carpeta, els fitxers floten al voltant del cigne"></p>

<p align="center"><img src="assets/ca/clean.png" width="760" alt="Neteja, amb cada mena de brossa com una esfera"></p>

## Com t'esborra coses

- Res sense el teu clic. El que és dubtós surt sense triar.
- Les memòries cau esperen un minut abans d'esborrar-se, i pots desfer-ho. Els teus fitxers van a la Paperera.
- De cada grup de duplicats o fotos semblants sempre en queda un.
- Només esborra directament en llocs coneguts. Mai no toca claus, contrasenyes, missatges ni fototeques.
- L'espai que diu és el que recuperes de debò, sense comptar dades compartides.
- El que demana contrasenya la demana macOS; Panorama no la veu mai.

La neteja s'ha provat amb carpetes de prova. Encara no s'han comprovat la neteja de fitxers reals, les tasques amb contrasenya, el núvol ni el correu real: repassa la llista abans de clicar i tingues una còpia de seguretat.

## Privacitat

No surt res del teu Mac, tret del que demanes: «Busca actualitzacions» pregunta a l'App Store i als webs de les teves apps, i «Correu» parla directament amb el teu servidor. La contrasenya del correu no es desa. «Pregunta a la IA» envia la pregunta a la IA que triïs, amb els noms, les rutes, les mides, les dates i l'origen dels fitxers marcats i del més gran que hi ha a dins. El que hi ha escrit en un fitxer només s'envia si cliques «Deixa-li llegir», sense els fitxers de claus i tapant el que sembla una contrasenya. Amb Ollama no surt res del Mac. A banda d'això, quan l'obres o hi tornes, i cada hora mentre és oberta, pregunta a GitHub si hi ha una versió nova, sense enviar res sobre tu, i ho pots desactivar al menú de l'app.

## Instal·lar

**[Descarrega Panorama](https://github.com/Brothapps/panorama/releases/latest/download/Panorama.dmg)**, obre el fitxer i arrossega Panorama a Aplicacions. Cal macOS 14 o posterior, i va tant amb Apple Silicon com amb Intel. Està signada i revisada per Apple.

### Compila-la tu

Es fa amb una sola ordre. Cal macOS 14 o posterior i les eines de Swift (`xcode-select --install`).

```bash
git clone https://github.com/Brothapps/panorama.git
cd panorama
./build.sh          # crea dist/Panorama.app
```

Després, arrossega `dist/Panorama.app` a Aplicacions.

## Desenvolupament

```bash
dist/Panorama.app/Contents/MacOS/Panorama --care-report    # què trobaria la neteja, sense tocar res
```

```bash
dist/Panorama.app/Contents/MacOS/Panorama --ask-check "$(mktemp -d)"    # comprova l'assistent amb programes simulats
```

## Altres apps de la família

- [Cosmorama](https://github.com/Brothapps/cosmorama): allibera el que deixen les eines de desenvolupament
- [Diorama](https://github.com/Brothapps/diorama): l'Escriptori net amb un clic
- [Sonorama](https://github.com/Brothapps/sonorama): el volum de cada app per separat
- [Botview](https://github.com/Brothapps/botview): què fan els teus agents de programació

## Col·laborar

S'accepten incidències i pull requests.

## Llicència

[MIT](LICENSE)
