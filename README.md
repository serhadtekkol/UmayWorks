<p align="center">
  <img src="docs/images/banner.png" alt="UmayWorks" width="100%">
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF">
  <img alt="Xcode gerekmez" src="https://img.shields.io/badge/Xcode-gerekmez-2EA043">
</p>

**UmayWorks**, yapay zekâ kodlama ajanlarıyla çalışan geliştiriciler için yazılmış yerel bir macOS terminalidir. Projelerini sağ panelden seçer, **Claude Code** ya da **Antigravity** oturumunu kaldığın yerden tek tıkla sürdürürsün. Hangi sekmede hangi ajanın çalıştığını ve her birinin ne kadar kotası kaldığını terminalden çıkmadan görürsün.

> Adını, Türk mitolojisinde ocağı ve çocukları koruyan **Umay**'dan alır. UmayWorks da projelerini, oturumlarını ve kotanı kollar.

<p align="center">
  <img src="docs/images/main-dark.png" alt="UmayWorks ana pencere: sekmeler, kullanım göstergeleri ve projeler paneli" width="92%">
</p>

---

## İçindekiler

- [Özellikler](#özellikler)
- [Ekran görüntüleri](#ekran-görüntüleri)
- [Gereksinimler](#gereksinimler)
- [Kurulum](#kurulum)
- [Kullanım](#kullanım)
- [Klavye kısayolları](#klavye-kısayolları)
- [Kullanım verisi nereden geliyor?](#kullanım-verisi-nereden-geliyor)
- [Proje algılama kuralları](#proje-algılama-kuralları)
- [Gizlilik](#gizlilik)
- [Proje yapısı](#proje-yapısı)
- [Geliştirme](#geliştirme)
- [Teşekkürler](#teşekkürler)

## Özellikler

**Terminal**
- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) tabanlı tam bir terminal: `xterm-256color`, login shell, sekmeler.
- Her sekme, içinde çalışan CLI'ı saniyede bir algılar. `claude`, `agy`, `codex` ya da `gemini` çalışıyorsa sekmenin başında aracın logosu ve rengi görünür. Komutu elle yazsan da çalışır.

**Projeler paneli**
- `~/Projeler` altındaki projeler, üst klasöre göre gruplanmış ve son değişikliğe göre sıralanmış olarak listelenir.
- Proje türü simgesi (Swift, Node, Python, Go, Rust, Xcode, Docker) ve git dalı (`.git/HEAD` doğrudan okunur, `git` çalıştırılmaz).
- Devam ettirilebilir bir Claude oturumu olan projelerde küçük bir Claude işareti görünür.
- **Sabitlenenler** bölümü, daraltılabilir gruplar ve sekmede açık olan projelerin vurgulanması.
- Arama kutusu proje adında ve dal adında arar.
- Sağ tık menüsünde: Terminalde aç, Claude / Antigravity ile devam et veya yeni oturum başlat, Sabitle, Finder'da göster, VS Code'da aç, Yolu kopyala.

**Tek tıkla ajan oturumu**
- Bir projede **Claude** ya da **Antigravity**'ye tıkla, sonra seç:
  - **Kaldığı yerden devam et:** `claude --continue` / `agy --continue`
  - **Yeni oturum başlat:** `claude` / `agy`
- Oturum, projenin klasöründe yeni bir sekmede açılır. Ajan kapandığında shell açık kalır.

**Kullanım göstergeleri**
- Claude, Codex, Antigravity ve Gemini için **5 saatlik** ve **haftalık** pencerede kalan kotayı gösteren halka göstergeler.
- Göstergenin üzerine gelince kalan yüzde ve sıfırlanmaya kalan süre görünür (ör. *Kalan %86 · 3 sa 23 dk sonra sıfırlanır*).
- Kota %30'un altına inince sarı, %10'un altına inince kırmızı olur.

**Görünüm**
- Hazır temalar: **UmayWorks**, **Solarized**, **Nord**, **Tokyo Night**. Her birinin açık ve koyu hali var.
- Görünüm: Sistem / Açık / Koyu. Değişiklik açık sekmelere anında uygulanır.
- Yazı tipi ve boyut (9–28 pt) seçimi. Ayarlar sekme çubuğundaki ⚙︎ düğmesinden açılır.

## Ekran görüntüleri

| Açık tema | Tokyo Night |
| --- | --- |
| <img src="docs/images/main-light.png" alt="Açık tema"> | <img src="docs/images/main-tokyo.png" alt="Tokyo Night teması"> |

| Tek tıkla devam et | Ayarlar |
| --- | --- |
| <img src="docs/images/launch.png" alt="Claude oturumunu kaldığı yerden sürdürme menüsü"> | <img src="docs/images/settings.png" alt="Ayarlar penceresi: görünüm, tema, yazı tipi, boyut"> |

> Görüntüler örnek projelerle hazırlanmış bir demo ortamında alınmıştır.

## Gereksinimler

| Gerekli | Neden |
| --- | --- |
| macOS 14 Sonoma veya üstü | SwiftUI ve SVG destekli `NSImage` |
| Xcode Command Line Tools | Derleme için (`xcode-select --install`). Tam Xcode gerekmez |

| İsteğe bağlı | Ne kazandırır |
| --- | --- |
| [Claude Code](https://docs.anthropic.com/en/docs/claude-code) (`claude`) | Claude ile aç / devam et |
| Antigravity CLI (`agy`) | Antigravity ile aç / devam et, yerel kota bilgisi |
| [CodexBar](https://github.com/steipete/CodexBar) | Claude, Codex ve Antigravity için gerçek kota yüzdeleri ve araç logoları |

## Kurulum

```bash
git clone https://github.com/serhadtekkol/UmayWorks.git
cd UmayWorks
./make-app.sh
open build/UmayWorks.app
```

`make-app.sh` release derlemesini yapar ve `build/UmayWorks.app` paketini oluşturur. Uygulamayı kalıcı olarak kurmak için:

```bash
cp -R build/UmayWorks.app /Applications/
```

> İlk derleme SwiftTerm'i indirir ve birkaç dakika sürebilir.

## Kullanım

1. **Proje aç:** Sağ paneldeki bir projenin üzerine gel ve terminal, Claude ya da Antigravity düğmesine bas.
2. **Oturumu sürdür:** Claude/Antigravity menüsünden *Kaldığı yerden devam et*'i seç. Daha önce oturum yoksa bu seçenek pasif görünür.
3. **Sabitle:** Sık kullandığın projeye sağ tıkla ve **Sabitle**'yi seç. Proje en üste çıkar.
4. **Kotanı izle:** Üstteki göstergeler kalan kotayı gösterir. Ayrıntı için göstergenin üzerine gel.
5. **Görünümü değiştir:** ⚙︎ düğmesinden tema, açık/koyu mod, yazı tipi ve boyutu seç.

## Klavye kısayolları

| Kısayol | İşlev |
| --- | --- |
| `⌘T` | Yeni sekme |
| `⌘W` | Sekmeyi kapat |
| `⌘1` – `⌘9` | 1–9. sekmeye geç |
| `⌘⇧[` / `⌘⇧]` | Önceki / sonraki sekme |
| `⌘B` | Projeler panelini göster/gizle |
| `⌘⇧F` | Proje aramasına odaklan |
| `⌘⇧R` | Proje listesini yenile |
| `↑` / `↓` | Projeler arasında gezin |
| `↩` | Seçili projeyi terminalde aç |
| `⌘↩` | Seçili projede Claude ile devam et |
| `⌥↩` | Seçili projede Antigravity ile devam et |
| `⌘+` / `⌘−` / `⌘0` | Yazı boyutunu büyüt / küçült / sıfırla |
| `⌘,` | Ayarlar |

## Kullanım verisi nereden geliyor?

UmayWorks hiçbir servise kendisi bağlanmaz ve hiçbir giriş bilgisini okumaz. Veriyi şu sırayla arar:

1. **CodexBar** kuruluysa: `CodexBarCLI usage --provider <ad> --json` dört sağlayıcı için paralel çalıştırılır. Bu yol gerçek kota yüzdelerini verir. Bir sağlayıcı takılırsa diğerleri etkilenmez.
2. CodexBar yoksa ya da bir sağlayıcı için veri dönmezse yerel kaynaklara düşer:
   - **Antigravity:** `agy usage`
   - **Claude:** `~/.claude/projects` altındaki oturum kayıtlarından son 5 saatin ve 7 günün token toplamı (yüzde değil, token sayısı)
   - **Codex:** `~/.codex/sessions` altındaki son `token_count` kaydı

Veri 5 dakikada bir (CodexBar yoksa 60 saniyede bir) ve paneldeki ↻ düğmesiyle yenilenir.

## Proje algılama kuralları

- `~/Projeler` altındaki bir klasör, içinde doğrudan bir dosya ya da `.git` veya bilinen bir proje dosyası varsa **kendisi bir projedir**.
- Yalnızca alt klasör içeren klasörler (ör. `~/Projeler/work`) **grup** sayılır ve içlerindeki klasörler proje olarak listelenir.
- Gizli klasörler atlanır. 12'den fazla proje içeren gruplar (ilki hariç) kapalı başlar.
- Uygulama `$HOME` değişkenine uyar. `~/Projeler` yoksa `~/projeler` kullanılır.

## Gizlilik

- Ağ isteği yok, telemetri yok.
- CodexBar çıktısından yalnızca sağlayıcı adı, yüzdeler, pencere süreleri ve sıfırlanma zamanları okunur. Hesap e-postası ve kimlik bilgileri hiçbir zaman çözümlenmez, gösterilmez ve saklanmaz.
- Araç logoları dağıtılmaz. CodexBar kuruluysa onun paketinden çalışma anında okunur, değilse SF Symbols kullanılır. Logolar sahiplerinin ticari markalarıdır.

## Proje yapısı

```
Sources/SerTerm/
├── App.swift               Uygulama, pencere, sekme çubuğu, ayarlar ve self-test
├── TerminalTab.swift       Sekme modeli, SwiftTerm görünümü, CLI algılama döngüsü
├── ProcessInspector.swift  Sekmedeki ön plan sürecini bulur (tcgetpgrp, proc_pidpath)
├── ProjectsSidebar.swift   Projeler paneli: satırlar, gruplar, sabitleme, menüler
├── ProjectScanner.swift    ~/Projeler taraması, proje türü ve git dalı
├── Launcher.swift          Claude/Antigravity komutlarını güvenli şekilde başlatır
├── UsageTracker.swift      CodexBar ve yerel kullanım kaynakları
├── UsagePanel.swift        Halka göstergeler
└── Themes.swift            Temalar ve ayar deposu
Scripts/
├── make-icon.swift         Uygulama simgesini çizer
└── make-banner.swift       README banner'ını çizer
make-app.sh                 Release derlemesi ve .app paketi
```

## Geliştirme

```bash
swift build -c release                 # derle
.build/release/SerTerm --self-test     # self-test'leri çalıştır
./make-app.sh                          # build/UmayWorks.app oluştur
```

Self-test, XCTest gerektirmeyen ve `assert` tabanlı kontrollerden oluşur. Kapsadığı konular: Claude oturum yolu kodlaması, shell'e güvenli tırnaklama, proje taraması ve türü, `.git/HEAD` okuma, CodexBar/`agy usage`/Codex çıktılarının ayrıştırılması, temalar ve yazı boyutu sınırları.

Simgeyi yeniden üretmek için:

```bash
swift Scripts/make-icon.swift /tmp/AppIcon.iconset
iconutil -c icns /tmp/AppIcon.iconset -o Assets/AppIcon.icns
```

## Teşekkürler

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm): terminal emülasyonu
- [CodexBar](https://github.com/steipete/CodexBar): kota verisi ve sağlayıcı logoları
