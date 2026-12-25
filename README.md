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

**Dashboard**
- Uygulama dashboard ile açılır; tüm sekmeler kapanınca da dashboard'a döner. Sekme çubuğundaki ⊞ düğmesi her an geri getirir.
- Her proje bir kutu: ad, git durumu (**Push edildi**, **N commit push edilmedi**, **N değişiklik commit edilmedi**, **Remote yok**, **Git yok**) ve son açılış ya da son değişiklik zamanı.
- Üstteki **Tümü / Push bekleyen / Değişiklik var** filtreleri.
- Sağ tık: Claude / Antigravity / Terminal ile aç, **Sabitle**, **Renk** (kutuya renkli şerit), Finder'da göster. Sabitlenenler en üstte durur.
- Çift tık Claude'u açar; klasörde önceki konuşma varsa `claude --continue` ile devam eder.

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
- Sekme kapatılırken onay istenir. İçinde Claude, Antigravity, Codex ya da Gemini çalışıyorsa önce `/exit` gönderilir, araç kapanınca sekme kapanır.

**Yapay zeka araçları**
- Ayarlar'da Claude, Antigravity, Codex ve Gemini tek tek açılıp kapatılabilir; kurulu olup olmadıkları da görünür.
- Kapalı araçlar kullanım panelinde, proje düğmelerinde, menülerde ve "nasıl açılsın?" sorusunda gösterilmez. Codex ve Gemini şimdilik yalnızca kullanım göstergesi olarak desteklenir.

**Notch görev paneli (umbar)**
- Notch artık ayrı uygulama **umbar** tarafından çizilir. UmayWorks kendi notch panelini göstermez.
- UmayWorks açık Claude ve Antigravity sekmelerinin durumunu (proje, sekme numarası, araç, model, *Düzenliyor: …*, *Soru: …*, *Bitti: …*) ve kalan kotaları `~/Library/Application Support/UmayWorks/notch.json` dosyasına yazar. Dosya değişince ve 5 saniyede bir güncellenir, UmayWorks kapanınca silinir. Ayarlar'da kapatılan araçların kotası yazılmaz.
- `umayworks://tab/<UUID>` adresi UmayWorks'ü öne getirir ve o sekmeyi seçer. Sekme yoksa yalnızca uygulama öne gelir.
- Ayrıntılı durum yalnızca UmayWorks'ün başlattığı Claude sekmelerinde vardır: bu sekmeler `claude --settings` ile, yalnızca o oturuma ait hook'larla açılır ve `~/.claude/settings.json` değiştirilmez. Antigravity ve elle yazılan `claude` için yalnızca *Çalışıyor / Bekliyor* gösterilir.

**Uzak Mac'ler**
- Ana ekrandaki *Uzak Mac'ler* bölümü açıkken aynı ağda Uzaktan Giriş'i açık Mac'ler (Bonjour `_ssh._tcp`) listelenir. Liste dışındaki bir Mac yalnızca `.local` adıyla, yerel ağ IP'siyle, Tailscale IP'siyle (`100.64.0.0/10`) ya da `known_hosts`'ta kayıtlıysa elle eklenebilir. Tailscale ile aynı ağda olmak gerekmez; Mac'i `100.x.y.z` adresiyle ekleyin.
- *Projeleri getir*, o Mac'teki Claude projelerini SSH ile okur: `~/.claude.json` dosyasından yalnızca proje klasörlerinin adları alınır. *Claude ile başlat* ve *Terminal* yeni bir sekmede o Mac'e bağlanır, proje klasörüne geçer ve `claude`'u başlatır. Uzak sekmede ⌘T aynı Mac ve klasörde yeni bir sekme açar. Bağlantı 10 dakika paylaşılır.
- Sağdaki projeler panelinin üstünde *Bu Mac* ve her uzak Mac için bir sekme vardır. Yeşil nokta o Mac'in şu an ağda göründüğünü gösterir (Bonjour ya da 22 numaralı port). Uzak sekmede o Mac'in projeleri listelenir ve aranabilir; her projede Terminal, Claude ve Antigravity düğmeleri vardır (yeni oturum ya da son konuşmaya devam). Açık oturumu olan proje işaretlenir, seçili sekmedeki *aktif* yazar.
- İlk kurulum için *Anahtarı kur*: gerekirse `ssh-keygen` ile anahtar oluşturur ve `ssh-copy-id` ile karşı Mac'e kopyalar. Sunucu anahtarını ve şifreyi sekmede siz onaylarsınız; UmayWorks şifre ya da anahtar saklamaz. Anahtarın parolası varsa macOS Anahtar Zinciri'ne kaydedilir (`ssh-add --apple-use-keychain`), proje listesi bu sayede parola sormadan çalışır. Sunucu anahtarı değişirse yeniden bağlanmaz, uyarı gösterir.
- Diğer Mac'in buraya bağlanabilmesi için bu Mac'te Sistem Ayarları › Genel › Paylaşma › Uzaktan Giriş'i kendiniz açın; UmayWorks bu ayarı değiştirmez.
- SSH oturumunda karşı Mac'in Anahtar Zinciri kilitli olduğundan Claude girişi okunamaz; uzak Claude başlatılmadan önce kilitliyse karşı Mac'in giriş şifresi bir kez sorulur (`security unlock-keychain`). Şifre UmayWorks'e gelmez, doğrudan karşı Mac'teki `security` komutuna girilir.
- Claude başlatma penceresindeki **Telefondan izle (Remote Control)** anahtarı açıkken Claude oturumları (yerel ve uzak) `--remote-control` ile başlar; Claude iPhone uygulamasında ve claude.ai/code'da görünür, oradan yazılabilir. claude.ai aboneliği gerekir (API anahtarı desteklenmez); konuşma Anthropic sunucularında da saklanır.
- Uzak Claude sekmeleri notch'ta görünmez ve sekme kapatılırken `/exit` gönderilmez.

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

Hazır sürüm universal'dır (Apple Silicon ve Intel). Kurmak için derleme ya da imzalama gerekmez.

| İsteğe bağlı | Ne kazandırır |
| --- | --- |
| [Claude Code](https://docs.anthropic.com/en/docs/claude-code) (`claude`) | Claude ile aç / devam et |
| Antigravity CLI (`agy`) | Antigravity ile aç / devam et, yerel kota bilgisi |
| Codex CLI (`codex`) | Codex kota yüzdeleri |
| [CodexBar](https://github.com/steipete/CodexBar) | Gemini kotası ve araç logoları |

## Kurulum

### Tek satır (önerilen)

Terminal'e yapıştırın:

```bash
curl -fsSL https://raw.githubusercontent.com/serhadtekkol/UmayWorks/main/install.sh | bash
```

[`install.sh`](install.sh) son sürümün hazır paketini [Releases](https://github.com/serhadtekkol/UmayWorks/releases/latest) sayfasından indirir, `/Applications/UmayWorks.app` olarak kurar ve açar. Aynı komut güncelleme için de kullanılır. 1.2.0'dan itibaren uygulama açılışta GitHub'daki [`VERSION`](VERSION) dosyasına bakar; yeni sürüm varsa sorar ve **Güncelle** denince kendini indirip yeniden başlatır. Bu yolla indirilen uygulama macOS'un "doğrulanmamış geliştirici" uyarısına takılmaz.

### DMG

[Releases](https://github.com/serhadtekkol/UmayWorks/releases/latest) sayfasından `UmayWorks.dmg`'yi indirin ve UmayWorks'ü Applications klasörüne sürükleyin. Uygulama Apple tarafından notarize edilmediği için ilk açılışta macOS engeller. **Sistem Ayarları › Gizlilik ve Güvenlik** bölümünde **Yine de Aç**'a basın. Bu yalnızca bir kez gerekir.

### Kaynaktan derleme

Universal derleme için Xcode gerekir.

```bash
git clone https://github.com/serhadtekkol/UmayWorks.git
cd UmayWorks
./make-app.sh
open build/UmayWorks.app
```

> İlk derleme SwiftTerm'i indirir ve birkaç dakika sürebilir.

## Kullanım

1. **Proje oluştur:** "Projeler" başlığının yanındaki klasör+ düğmesine bas, bir klasör seç ya da "Yeni Klasör" ile oluştur. Klasör listeye sabitlenir ve **Claude mı, Antigravity mi?** diye sorulur. Klasörde önceki konuşma varsa kaldığı yerden devam edilir, yoksa yeni oturum başlar. `~/Projeler` dışındaki klasörler de listede kalır.
2. **Proje aç:** Sağ paneldeki bir projenin üzerine gel ve terminal, Claude ya da Antigravity düğmesine bas.
3. **Oturumu sürdür:** Claude/Antigravity menüsünden *Kaldığı yerden devam et*'i seç. Daha önce oturum yoksa bu seçenek pasif görünür.
4. **Sabitle:** Sık kullandığın projeye sağ tıkla ve **Sabitle**'yi seç. Proje en üste çıkar.
5. **Kotanı izle:** Üstteki göstergeler kalan kotayı gösterir. Ayrıntı için göstergenin üzerine gel.
6. **Görünümü değiştir:** ⚙︎ düğmesinden tema, açık/koyu mod, yazı tipi ve boyutu seç.

## Klavye kısayolları

| Kısayol | İşlev |
| --- | --- |
| `⌘T` | Yeni sekme |
| `⌘W` | Sekmeyi kapat (onay ister, çalışan ajana `/exit` gönderir) |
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

Veri şu sırayla aranır:

1. **Doğrudan kaynaklar** (CodexBar'ın kullandığı yöntemlerin aynısı, CodexBar gerekmez):
   - **Claude:** Claude Code'un Anahtar Zinciri'ne kaydettiği oturum anahtarı (`Claude Code-credentials`, yoksa `~/.claude/.credentials.json`) ile `api.anthropic.com/api/oauth/usage` sorgulanır. 5 saatlik ve haftalık kota yüzdesi gelir.
   - **Codex:** `codex app-server` başlatılır ve `account/rateLimits/read` sorulur.
2. **CodexBar** kuruluysa, yalnızca doğrudan kaynağın veri vermediği sağlayıcılar için (ör. Gemini) `CodexBarCLI usage --provider <ad> --json` paralel çalıştırılır.
3. Hâlâ veri yoksa yerel kaynaklar:
   - **Antigravity:** `agy usage`
   - **Claude:** `~/.claude/projects` altındaki oturum kayıtlarından son 5 saatin ve 7 günün token toplamı (yüzde değil, token sayısı)
   - **Codex:** `~/.codex/sessions` altındaki son `token_count` kaydı

Veri 3 dakikada bir ve paneldeki ↻ düğmesiyle yenilenir. `SerTerm --usage-probe` doğrudan kaynakların sonucunu terminale yazar.

> Claude'un kullanım servisi Anthropic tarafından resmî olarak belgelenmemiştir ve haber verilmeden değişebilir. Oturum anahtarının süresi dolmuşsa yenilenmez; Claude Code bir kez kullanıldığında tazelenir.

## Proje algılama kuralları

- `~/Projeler` altındaki bir klasör, içinde doğrudan bir dosya ya da `.git` veya bilinen bir proje dosyası varsa **kendisi bir projedir**.
- Yalnızca alt klasör içeren klasörler (ör. `~/Projeler/work`) **grup** sayılır ve içlerindeki klasörler proje olarak listelenir.
- Gizli klasörler atlanır. 12'den fazla proje içeren gruplar (ilki hariç) kapalı başlar.
- Uygulama `$HOME` değişkenine uyar. `~/Projeler` yoksa `~/projeler` kullanılır.

## Gizlilik

- Telemetri yok. Ağ istekleri: Claude kotası için `api.anthropic.com`, açılışta sürüm kontrolü için `raw.githubusercontent.com` ve güncelleme indirilirken `github.com`. Uzak Mac'ler bölümü açıkken yerel ağda Bonjour taraması yapılır; SSH bağlantısı yalnızca seçtiğiniz Mac'e kurulur.
- Notch durumu için Claude hook'ları her olayı geçici klasördeki (`$TMPDIR/umayworks-status/`) sekmeye ait bir dosyaya yazar. UmayWorks bunlardan proje adlarını, son işlemi ve kotaları içeren `~/Library/Application Support/UmayWorks/notch.json` dosyasını üretir. Bu dosyalar bilgisayardan çıkmaz.
- Claude oturum anahtarı yalnızca bu istekte kullanılır. Hiçbir yere kaydedilmez, gösterilmez ya da log'a yazılmaz. macOS ilk seferde Anahtar Zinciri erişimi için izin isteyebilir.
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
├── Dashboard.swift         Dashboard: proje kutuları, git durumu, renk ve sabitleme
├── DirectUsage.swift       Claude ve Codex kotalarını doğrudan okur
├── Updater.swift           Açılışta sürüm kontrolü ve kendini güncelleme
├── UsageTracker.swift      CodexBar ve yerel kullanım kaynakları
├── UsagePanel.swift        Halka göstergeler
└── Themes.swift            Temalar ve ayar deposu
Scripts/
├── make-icon.swift         Uygulama simgesini çizer
├── make-banner.swift       README banner'ını çizer
└── release.sh              dist/UmayWorks.zip ve .dmg üretir
make-app.sh                 Universal release derlemesi ve .app paketi
install.sh                  Tek satırlık kurulum betiği
```

## Geliştirme

```bash
swift build -c release                 # derle
.build/release/SerTerm --self-test     # self-test'leri çalıştır
./make-app.sh                          # build/UmayWorks.app oluştur (universal)
Scripts/release.sh                     # dist/ altında zip ve dmg
gh release create vX.Y.Z dist/UmayWorks.zip dist/UmayWorks.dmg
```

Yeni sürüm: `VERSION`'ı artır, `Scripts/release.sh`, `gh release create`, **en son** `VERSION`'ı pushla. Önce pushlanırsa açık uygulamalar henüz olmayan sürümü görür; uygulama bunu fark edip güncellemeyi iptal eder ama kullanıcı boşuna uyarı görür.

Self-test, XCTest gerektirmeyen ve `assert` tabanlı kontrollerden oluşur. Kapsadığı konular: Claude oturum yolu kodlaması, shell'e güvenli tırnaklama, proje taraması ve türü, `.git/HEAD` okuma, Claude/Codex kota yanıtlarının, CodexBar/`agy usage`/Codex çıktılarının ayrıştırılması, temalar ve yazı boyutu sınırları.

Simgeyi yeniden üretmek için:

```bash
swift Scripts/make-icon.swift /tmp/AppIcon.iconset
iconutil -c icns /tmp/AppIcon.iconset -o Assets/AppIcon.icns
```

## Teşekkürler

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm): terminal emülasyonu
- [CodexBar](https://github.com/steipete/CodexBar): kota verisi ve sağlayıcı logoları
