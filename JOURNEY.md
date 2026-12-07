# Totono di Apple Silicon — Catatan Perjalanan Debug

Dokumen ini merekam seluruh perjalanan menjalankan **YOU and ME and HER: A Love Story**
(君と彼女と彼女の恋。 / "Totono", Nitroplus) di MacBook Pro M5 (macOS 27, Apple
Silicon) lewat **BridgePlay** — dari pasang patch 18+, lewat berbagai teori yang
ternyata salah, sampai akhirnya menemukan biang crash yang sebenarnya.

Ditulis sebagai catatan teknik + "labor of love" buat VN ini.

---

## TL;DR

- Game jalan mulus berjam-jam di Mac via BridgePlay, **kecuali** crash konsisten
  di satu scene (scene Aoi "God", pas langit balik normal setelah pilih *stop her*).
- Selama berhari-hari crash ini **disangka** masalah GPU: *geometry shader stream
  output / transform feedback* yang Metal nggak punya. Dibangun patch DXVK lengkap
  buat itu. **Itu ternyata red herring.**
- **Breakthrough:** ambil *module map* Wine (`WINEDEBUG=+loaddll`) → petakan alamat
  crash → crash-nya **bukan di grafis sama sekali**, tapi di **`xaudio2_7.dll`**,
  tepatnya fungsi **`FAudio_INTERNAL_Convert_S16_To_F32_SSE2`** (konversi sampel
  audio 16-bit → float32). Loop konversinya nulis melewati ujung buffer tujuan →
  write page fault.
- Artinya: ini **bug subsistem AUDIO (FAudio)**, bukan keterbatasan Metal. Jauh
  lebih bisa diperbaiki secara prinsip.

---

## Babak 1 — Pasang patch 18+ (restore/uncut)

Tujuan awal: pasang restore patch 18+/DLC ke versi Steam (all-ages) di Mac.

- Patch berupa installer `.exe` (Visual Patch, self-locating).
- VMware Fusion di Apple Silicon **nggak dukung Shared Folders** (HGFS) buat guest
  Windows ARM — nggak ada panel "Sharing".
- Solusi: transfer lewat **SMB / File Sharing over NAT** (Mac di `192.168.141.1`),
  jalankan installer di Windows VM, salin file hasil patch balik ke Mac.
- Dibikin **backup zip reusable** (bukan .exe) biar reproduksi gampang: berisi
  `patch/_base.npk` (uncut, 624 MB), `script.npk`, `system.npk`, `Totono_Manual.pdf`,
  checksum SHA-256, plus `apply-to-steam.command`.
- Diterapkan ke folder Steam asli, hash diverifikasi cocok. ✅

Pelajaran: file game di library Steam Mac itu **binary Windows** (dijalankan Proton-
style oleh BridgePlay), jadi patch `.npk` bersifat data lintas-platform.

## Babak 2 — Scene "God" crash: era tebak-tebakan

Game jalan, tapi crash di scene spesifik:

```
wine: Unhandled page fault on write access to 0F8D5D14 at address 761BC94E
```

- Ganti-ganti backend BridgePlay (`BACKEND=dxvk` / `dxmt` / `wined3d` / `d3dmetal`)
  di `gamefixes/1293820.conf`. Semua tetap crash di titik yang sama.
- Log DXVK nampilin:
  `CreateGeometryShaderWithStreamOutput: Transform feedback not supported by device`
  dan `Metal does not support disabling primitive restart`.
- **Hipotesis (yang ternyata salah):** scene ini pakai *geometry shader with stream
  output* (transform feedback) buat efek warp langit. Metal **memang** nggak punya
  geometry shader stage maupun transform feedback (by design) — jadi disimpulkan
  inilah akar crash-nya.

## Babak 3 — Membangun patch DXVK (usaha besar di jalur yang salah)

Mengejar hipotesis transform feedback, dibangun proyek patch DXVK "graceful
degradation":

1. **Patch source DXVK 1.10.3** — ubah `CreateGeometryShaderWithStreamOutput` biar
   mengembalikan geometry shader stub yang valid (tanpa stream output) daripada
   `DXGI_ERROR_INVALID_CALL` + null, supaya game nggak null-deref.
2. **Build cross i686** (meson + mingw-w64 GCC 16). Sempat ketemu masalah GCC 16
   drop `<cstdint>` implicit → diakali cross-file yang force-include `<cstdint>`.
3. Build sukses, tapi **DXVK vanilla gagal bikin D3D11 device** di MoltenVK
   BridgePlay (gagal semua feature level) — karena nggak punya patch macOS privat
   BridgePlay. Launch jadi crash.
4. **Pivot ke binary patch**: bedah `d3d11.dll` stock BridgePlay (masih ada COFF
   symbol table!), temukan fungsi target via disasm, patch 2 byte-site:
   - NOP cabang error transform-feedback.
   - Paksa `moduleInfo.xfb = null`.
   Teknik ini rapi dan **secara mekanis berhasil** (DLL patched ke-load, device
   kebikin, game render).

**Tapi game tetap crash di scene yang sama.** Alamat crash nyaris identik
(`761BC94E` / `761BCA29`). Itu petunjuk besar yang sempat terlewat: kalau patch
grafis nggak menggeser titik crash sama sekali, mungkin crash-nya bukan di grafis.

## Babak 4 — Breakthrough: ambil module map

Daripada terus menebak dari baris log pertama yang mencurigakan, akhirnya ambil
**backtrace yang sebenarnya** lewat module map Wine:

- Suntik `WINEDEBUG=+loaddll` — lewat **Steam Launch Options**
  (`WINEDEBUG=+loaddll %command%`), karena BridgePlay regenerate launcher-nya tiap
  launch sehingga edit file launcher ketimpa.
- Dari log, petakan alamat fault `0x761BC94E` ke modul yang ke-load:

  | Modul | Base |
  |---|---|
  | `Mware.dll` (engine game) | `0x10000000` |
  | `d3d11.dll` (DXVK) | `0x7A6C0000` |
  | **`xaudio2_7.dll`** | **`0x761b0000`** ← mencakup `0x761BC94E` |

- Disasm `xaudio2_7.dll` di RVA `0xC94E` / `0xCA29`:
  ```
  1000c94e:  fstp DWORD PTR [ebx+0x4]      ; store float sample
  1000ca29:  fstp DWORD PTR [ebx+eax*4]    ; store float sample
  ```
  Keduanya **penulisan sampel float ke buffer** `[ebx+...]`.
- Simbol fungsinya: **`FAudio_INTERNAL_Convert_S16_To_F32_SSE2`**.

**Akar crash yang sebenarnya:** XAudio2 di Wine diimplementasikan oleh **FAudio**
(reimplementasi open-source). Rutin konversi sampel 16-bit→float32-nya memproses
mundur dari ujung buffer; saat `count` sampel melebihi kapasitas buffer tujuan,
penulisan pertama sudah melewati ujung → **write page fault**. Scene "God"
memicu pemutaran audio (kemungkinan trek audio movie ASF/WMV lewat gstreamer →
FAudio) dengan ketidakcocokan ukuran buffer.

> "Transform feedback" cuma peringatan non-fatal yang di-handle DXVK sendiri —
> game tidak pernah crash karenanya. Seluruh Babak 3 menembak hal yang salah.

## Babak 5 — Coba XAudio2 asli Microsoft

Logika: kalau bug-nya di FAudio, pakai XAudio2 asli Microsoft.

- Download **DirectX End-User Runtime June 2010** (redist resmi MS), extract
  `xaudio2_7.dll` 32-bit asli, taruh di folder game.
- Override: `WINEDLLOVERRIDES="xaudio2_7=n"` (native) lewat Steam Launch Options.
- Hasil: override **berhasil** (native ke-load, bukan builtin lagi), tapi muncul:
  ```
  XAudio2 failed to initialize.
  ```
  XAudio2 asli butuh stack audio Windows beneran; di bawah Wine dia nggak bisa
  inisialisasi endpoint audio. Jadi native menukar "crash" dengan "nggak ada audio
  sama sekali" — belum menang. Override di-revert.

## Status sekarang

- **Game jalan di Mac** (BridgePlay, FAudio builtin), audio normal di seluruh game,
  **kecuali crash di scene "God"** karena bug overflow konversi sampel FAudio.
- Akar masalah sudah **tepat & sempit**: `FAudio_INTERNAL_Convert_S16_To_F32`
  nulis melewati buffer tujuan untuk audio tertentu di scene itu.

## Arah yang realistis ke depan

1. **FAudio versi lebih baru** — bug ini di library open-source yang aktif;
   runtime yang lebih baru (engine CrossOver lebih baru, Whisky, atau BridgePlay
   update) mungkin sudah memperbaikinya. Risiko: ABI PE↔unixlib antar-versi Wine.
2. **Patch/guard FAudio sendiri** — titik crash sudah diketahui persis, tapi loop
   SSE2/FPU ini butuh tahu kapasitas buffer tujuan buat clamp yang aman; belum ada
   bound yang bisa dipakai tanpa menebak. Risiko audio rusak.
3. **Lapor upstream FAudio** dengan repro presisi (fungsi + konteks scene).
4. **Pragmatis:** mainkan seluruh game di Mac; khusus scene "God" pakai Windows VM
   (software/WARP) — satu scene saja.

## Pelajaran utama

> **Ambil backtrace/module map SEBELUM menebak dari log.** Baris log paling
> mencurigakan ("transform feedback not supported") bukan penyebab crash. Satu
> perintah `WINEDEBUG=+loaddll` menyelesaikan apa yang berhari-hari gagal
> dipecahkan oleh teori GPU. Kompleksitas ≠ penyebab; ukur dulu, baru patch.

---

### Catatan: README.md sudah usang

`README.md` di repo ini ditulis saat masih menganut hipotesis transform feedback.
Kesimpulannya **salah** — crash-nya audio (FAudio), bukan geometry shader. Patch
DXVK (`patches/`, `patch-dll.py`, `build.sh`) tetap menarik secara teknik sebagai
latihan binary-patching, tapi **tidak relevan** dengan crash ini. README perlu
diperbarui / diberi catatan.

---

## Babak 6 — Obsesi, data game dibongkar, dan dua tersangka yang gugur (2026-12-07)

Pemicu babak ini: pertanyaan "orang bisa porting macam-macam pakai AI (Bun Zig→Rust,
White Album 2 Mobile pakai Codex), masa Totono nggak bisa?" Risetnya meluruskan
beberapa hal, lalu berujung pada pembongkaran data game yang sesungguhnya.

### Pelajaran riset: kenapa proyek "porting pakai AI" itu bisa
- Bloodborne PC port & decomp game (Ocarina of Time ~2 tahun) itu **kerja manusia**,
  reverse-engineering, **bukan sihir AI**.
- Yang sukses pakai AI (Bun, migrasi Google 500jt baris, Microsoft) semuanya punya
  **satu hal sama: oracle otomatis** (test suite / compiler) yang bisa bilang
  "benar/salah" ribuan kali. AI kuat karena bisa nebak 10.000× **dan ada yang ngecek**.
- **White Album 2 Mobile** (repo yang jadi pemicu) ternyata **nulis ulang engine di
  Godot** (bukan nambal Wine), dan **berdiri di atas port Godot yang sudah ada**
  (dorakyuraduang) + punya **~40 test**. Codex cuma 1 baris di credits. Dia **nggak**
  reverse-engineer engine Leaf dari nol.
- Untuk Totono: engine **Mware (Nitroplus)**, dan **nggak ada** fondasi reimplement
  seperti itu. "Port ala WA2" = reverse-engineer VM + renderer + audio dari nol =
  proyek multi-orang multi-tahun. Bukan karena skill kurang; **start-point-nya beda jurang.**

### Terobosan nyata: data game sekarang 100% terbuka di Mac
- Format arsip game = **NPK3** (terkonfirmasi dari header tiap `.npk`).
- Dari source tool komunitas (`marcussacana/MwareStuff`) didapat **spec format penuh +
  AES-256-key** untuk Totono Steam.
- **Ditulis extractor + repacker NPK3 clean-room sendiri di Python** (AES-256-CBC per-blob
  + zstd per segmen) — **tanpa menjalankan tool Windows apa pun.**
- Terbukti benar lewat **round-trip oracle**: repack → ekstrak ulang → **6349/6350 file
  byte-identik** saat satu file diganti. Repacker bersifat bedah-presisi (file lain
  disalin ciphertext apa adanya).
- Hasil: `sound.npk` (379 file: bgm + se) & `voice.npk` (6350 voice) terbuka penuh,
  nol error decode. **Kapabilitas permanen** — bisa bongkar/kemas ulang data Totono kapan saja.

### Tersangka #1 (GUGUR): klip stereo tunggal
- Probe format semua audio: dari **6350 voice yang semuanya mono**, cuma **SATU stereo**
  — `media/voice/a22/1100010a01se.ogg` (juga satu-satunya ber-suffix `se`). Anomali ganda.
- Hipotesis: klip stereo di jalur yang kebiasaannya mono → ketidakcocokan channel →
  overflow konversi.
- Aksi: re-encode ke mono (oggenc), repack `voice.npk`, deploy.
- **Hasil: masih crash, alamat identik `761BCA29`.** → Bug **bukan di isi/format file audio.**

### Tersangka #2 (GUGUR): buffer decode kekurangan headroom
- Baca source FAudio: `FAudio_INTERNAL_Convert_S16_To_F32_SSE2(src, dst, len)` nulis
  **tepat `len` float tanpa cek kapasitas**. `dst = audio->decoded_audio`, dialokasi
  `decodeSamples × 4` byte di `resize_decoded_audio_buffer`.
- Dugaan sebab luber: `toDecode` membesar karena **resample/frequency-ratio > 1**
  (SE di-pitch) dan/atau **tail-decode +2 frame** — keduanya bisa nulis lewat ujung.
- `xaudio2_7.dll` ternyata **punya symbol lengkap** → **binary-patch 1 byte**:
  `shl $0x2` → `shl $0x4` di `resize_decoded_audio_buffer` (alokasi buffer decode **4×**,
  clip-agnostic, nol artifact). Dipasang di 3 salinan 32-bit (runner, engine, prefix `syswow64`).
- **Hasil: masih crash.** → Buffer 4× nggak nolong.

### Status setelah Babak 6
- Semua patch **sudah di-revert**, sistem bersih (md5 `voice.npk`, `Mware.dll`,
  `xaudio2_7.dll` kembali ke aslinya). Tidak ada regresi.
- **Yang pasti:** crash tetap `FAudio_INTERNAL_Convert_S16_To_F32_SSE2` @ `761BCA29` —
  overflow tulis saat konversi S16→F32. Bukan grafis, bukan CG, bukan engine, bukan isi klip.
- **Yang belum terpecahkan:** *sebab sizing* persisnya. Fakta bahwa **4× buffer tetap
  gagal** melemahkan teori "kurang bantal sedikit" — baunya `len` yang diminta bernilai
  **salah besar** (bukan cuma lebih beberapa frame), atau DLL yang ter-load bukan yang
  dipatch (belum dikonfirmasi via `+loaddll` path mana dari 3 salinan), atau `dst` di
  jalur konversi yang lain.

### Arah berikutnya (kalau dilanjut nanti)
1. **Instrumentasi runtime** = jalan yang bener sekarang: build FAudio yang nge-log
   `len`, kapasitas `dst`, `nChannels`, `freqRatio` tepat sebelum fault → lihat angka
   salahnya di mana. Ini proyek build Wine beneran, bukan tebakan lagi.
2. **Konfirmasi DLL yang ter-load** via `WINEDEBUG=+loaddll` (log-nya nunjukin path) —
   mastiin patch kena di salinan yang benar sebelum menyimpulkan patch gagal.
3. Pragmatis: tetap **tamat via VM** (Mware + XAudio2 Windows asli, tanpa bug FAudio).

### Pelajaran Babak 6
> **Tes membunuh hipotesis, dan itu kemajuan.** Dua tebakan yang "masuk akal banget"
> (klip stereo, buffer kurang bantal) dua-duanya gugur di game — tapi tiap kegagalan
> mempersempit ruang. Membangun **oracle dulu** (round-trip NPK3) sebelum percaya ke
> tool adalah pola yang sama yang bikin proyek AI skala besar berhasil. Yang belum ada
> di sini justru oracle untuk bug-nya sendiri: tanpa log runtime, kita masih setengah menebak.

---

## Babak 7 — Diagnosa hemat: baca log + script, bukan buka game (2026-12-07)

Setelah patch buffer 4× gagal, ganti strategi: **ukur tanpa menebak**, dan **tanpa
buka game sama sekali** (hemat siklus tes). Semua temuan di bawah murni dari log Wine,
ekstraksi arsip, dan pembacaan script.

### Tools yang dibangun & disimpan (`tools/`)
Supaya nggak hilang (scratchpad sesi non-persisten), tool clean-room disimpan di repo:
- **`tools/npk3.py`** — extractor NPK3 (AES-256-CBC/PKCS7 + zstd). Key Steam terverifikasi.
- **`tools/npk3_repack.py`** — repacker bedah-presisi (ganti 1 file, sisanya ciphertext
  apa adanya). Terbukti via round-trip (ekstrak-ulang byte-identik).
- **`tools/README.md`** — setup venv, format NPK3, key, dan **peta arsip** lengkap.

### Step A — log `+loaddll`: DLL yang benar + pemicu sebenarnya
Dari `.../bridgeplay/launchers/1293820/bridgeplay-wine.log`:
- DLL yang ke-load: `C:\windows\system32\xaudio2_7.dll @ 761B0000: **builtin**` — yaitu
  dari wine lib `i386-windows` (yang **memang kita patch**). Jadi lokasi patch benar.
- **Temuan besar:** tepat sebelum crash, thread lain **menghajar pipeline media**:
  `winegstreamer`, `quartz` (DirectShow), `msdmo`, `mfplat`, `winedmo`, dan
  `dmo:video_processor_Get{Output,Input}Status` berulang-ulang. → **ada pemutaran VIDEO**
  pas scene itu. Ini petunjuk yang hilang di babak-babak sebelumnya.

### Output ekstraksi — ternyata ADA movie (klaim lama salah)
`dx.npk` (411 MB) = **14 file `.wmv`** (lihat peta di `tools/README.md`). Dua di antaranya
**WMA Pro @ 440 kbps** (`mv_bl`, `mv_bs`) — tapi lewat identifikasi frame + referensi
script, keduanya ternyata **movie layar TITLE** ("debug console" meta), **bukan scene God**.
`mv_36ek60l`/`mv_n8gk60l` = movie ED lagu per-heroine.

### Pin scene God via SCRIPT (bukan guide)
Ekstrak `script.npk` (1459 `.nut` Squirrel). Grep `-a` (file biner) ketemu script scene
**"Call God" = `media/script/nut/z9101.nut`** (cocok Phase 8 di walkthrough komunitas,
pilihan *Stop her / Let her do it*). Urutan audio-visual-nya, apa adanya dari string script:
- `CreateSE SE01` + `MusicStart` (bgm)
- `cg/data/noize_01_00_0.png` + `Scale` + **`Shake`** (efek distorsi)
- `CreateOPMovieSPvol dx/mv_z01.wmv` — **video VC1, TANPA track audio**
- **`CreateVOICESE`** muter **dua voice barengan**: pasangan `z90/…` + `z91/…`
  (suara Aoi digandakan), banyak klip berurutan (`0100010a02`, `1100010a02`, …).

### Probe klip scene God
120 klip `z90/`+`z91/` → **semua mono 44100 normal, nol outlier format**. Tidak ada
file "jahat". Patch 18+ (`_base.npk`) juga **tidak** menambah movie atau klip `se`.

### Vonis Babak 7 (berbasis data)
Crash **bukan** disebabkan file tertentu. Yang terjadi: scene God memutar **dua voice
serempak + SE + BGM + efek**, sambil **decode video VC1 berat** — dan di bawah beban/konfig
playback itu, sizing buffer FAudio meleset. **Ini bug saat PLAYBACK, file-agnostic.**

Konsekuensi penting (jawaban "bisa nggak di-mute/skip filenya?"):
> **Tidak.** Overflow terjadi saat decode per-quantum, ditentukan **parameter cara main**
> (ratio/pitch + mixing banyak voice), bukan isi/panjang file. Klip silent/pendek pun
> di-decode dengan cara sama → tetap luber di quantum pertama. Mengganti byte ogg/wmv
> tidak menyentuh penyebab. Satu-satunya pengungkit "data-side" yang nyata adalah
> **SCRIPT** (`z9101.nut`) yang memutuskan *bagaimana* audio dimainkan — tapi itu edit
> bytecode Squirrel (lebih berat & berisiko).

### Opsi tersisa (jujur, dengan peluang)
| Opsi | Effort | Peluang |
|---|---|---|
| Edit script `z9101.nut` (neuter/skip VOICESE doubled) | sedang–tinggi | ~35% |
| Binary-patch clamp `FAudio_INTERNAL_DecodeBuffers` (cegah tulis lewat buffer) | sedang | ~40% |
| Tutup ke VM (tamat via XAudio2 Windows asli) | nol | 100% playable |

### Angka teknis untuk referensi (xaudio2_7.dll, i386 builtin, base 0x10000000)
- `FAudio_INTERNAL_Convert_S16_To_F32_SSE2` @ RVA `0xC900` (fault site `761BC94E`/`761BCA29`)
- `resize_decoded_audio_buffer` @ RVA `0x1F840`; alokasi = `decodeSamples<<2` byte
  (pola `89 43 68 c1 e0 02 …` di file-offset `0x1F873`; patch gagal: `02`→`04` di `0x1F878`)
- `FAudio_INTERNAL_DecodeBuffers`, `FAudio_INTERNAL_DecodePCM16` — call path konversi

### Pelajaran Babak 7
> **Log + script = oracle murah.** Tanpa satu pun buka game, kita: mastiin DLL yang benar,
> menemukan pipeline video yang terlewat, membongkar seluruh arsip, dan memaku scene
> crash sampai level pemanggilan audio. Hasilnya bukan yang diharap (jalur file-swap mati),
> tapi vonisnya solid dan berbasis bukti — bukan tebakan. "Hemat" di sini artinya ngukur
> dulu dari artefak yang sudah ada sebelum minta effort (tes game / build).
