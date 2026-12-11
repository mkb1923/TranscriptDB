# TranscriptDB v2 — Öğrenci Bilgi Sistemi

SQL Server veritabanı (**TranscriptDB**) ve ASP.NET Core 8 MVC web uygulaması (**TranscriptWeb**).
v2; arayüzü baştan tasarlar (LexiPath'ten esinlenen sıcak kahve/krem/bakır palet, açık/koyu tema, TR/EN),
her rol için ayrı panel ekler ve veritabanı kurallarını genişletir. Orijinal sürüm değiştirilmeden
`TranscriptDB_original.zip` olarak saklanır; v1 belgeleri `docs/` klasöründedir.

## Hızlı başlangıç (Windows)

| Dosya | Ne yapar |
|---|---|
| **Kurulum.cmd** | Ön koşulları denetler, SQL Server'ı bulur, veritabanını kurar ya da güvenle günceller, uygulamayı `app\` klasörüne derler, demo hesaplarına parola atar. |
| **Baslat.cmd** | Uygulamayı başlatır (boş ilk port, 5080'den itibaren) ve tarayıcıyı açar. |
| **Testler.cmd** | Veritabanı testlerini ayrı bir `TranscriptDB_Test` kopyasında çalıştırır, sonra projeyi derler. Asıl veritabanına dokunmaz. |

Gerekenler: .NET 8 SDK, `sqlcmd` ve bir SQL Server örneği (Express, Developer veya LocalDB). Eksik olanlar için
kurulum `winget` ile yüklemeyi önerir. NuGet paketleri için ilk derlemede internet gerekir.

Seçenekler: `Kurulum.cmd -Server ".\SQLEXPRESS"` · `-SqlUser sa` (SQL kimlik doğrulaması) · `-NoDemo` (demo verisi yok)
· `-Rebuild` (aşağıya bakın). Gözetimsiz kurulumda demo parolası `TDB_DEMO_PASSWORD` ortam değişkeninden okunabilir.

### Veri güvenliği

- `TranscriptDB` **yoksa**: 00–07, 08b, 10, 11, 12 (demo verisi) ve uygulama kullanıcısı kurulur.
- `TranscriptDB` **varsa**: önce `COPY_ONLY` yedek alınır (SQL Server'ın varsayılan yedek klasörüne
  `TranscriptDB_kurulum_<tarih>.bak`), sonra yalnızca yeniden çalıştırılabilir v2 betikleri (10, 11) uygulanır.
  Tablo silinmez, satır silinmez.
- `-Rebuild`: veritabanı yalnızca yedek alındıktan **ve** kullanıcı `SIL` yazdıktan sonra silinip yeniden kurulur.
- Geliştirici betikleri `run_all.ps1` / `run_all.sh` eskiden doğrudan siliyordu; artık önce `SIL` onayı istiyor.

## Demo hesapları

Parola, kurulumda sizin seçtiğiniz demo parolasıdır (tüm demo hesapları için aynı). Giriş ekranında demo
kullanıcı adları yalnızca demo verisi kurulduysa gösterilir.

| Rol | Kullanıcı | Not |
|---|---|---|
| Yönetici | `admin` | Üniversite istatistikleri, kullanıcı/rol, yapı, dönem, açılış, ayar, denetim |
| Kayıt ofisi | `registrar`, `registrar2` | Onay kuyrukları, öğrenci kayıtları, mezuniyet, resmi transkript |
| Öğretim üyesi | `akara`, `esahin`, `zkoc` … (11 kişi) | Kendi şubeleri |
| Öğrenci | `ayse.yildiz`, `emre.dogan`, `mehmet.ozturk`, `nisan.ekinci` … | Aktif öğrenciler |
| Öğrenci (mezun) | `elif.yildirim`, `burak.sen`, `zeynep.ates` | Mezuniyet koşullarını sağlayarak mezun edildi |
| Öğrenci (uzaklaştırılmış) | `ece.aksoy` | |

Demo verisi gerçek prosedürlerle üretilir: 3 fakülte, 5 bölüm, 2 program (240 AKTS, 8 yarıyıllık müfredat),
2022 Güz–2027 Bahar dönemleri, notlar, tekrarlar, bu döneme kadar işlenmiş yoklama, sınav takvimi,
bekleyen kayıt talepleri, not düzeltme talebi ve resmi transkript talepleri.

## Roller ve ekranlar

Yetkilendirme iki katmanda uygulanır: her controller `[Authorize(Roles=…)]` ile korunur ve her prosedür
`@actor_user_id` ile rolü yeniden denetler. Öğrenci kimliği URL'den değil oturumdan alınır.

- **Öğrenci:** genel bakış (GNO, AKTS, bu dönem, devamsızlık, yaklaşan sınavlar, bildirimler), transkript + PDF,
  performans grafikleri, etkileşimli hedef GNO simülatörü (sunucu doğrulamalı), ders seçimi (ön koşul, kontenjan,
  saat çakışması ve AKTS sınırı denetimi; onaylı kayıt), haftalık program, sınav takvimi, devam durumu,
  mezuniyet ilerlemesi (müfredat haritası), resmi transkript talebi, bildirimler.
- **Öğretim üyesi:** şubelerim, not defteri ve toplu puan girişi, değerlendirme tanımlama ve sınav planlama,
  oturum açma ve yoklama, sınıf analizi (dağılım, değerlendirme ortalamaları, harf notları, risk altındakiler),
  not kesinleştirme, gerekçeli not düzeltme talebi.
- **Kayıt ofisi:** onay kuyrukları özeti, öğrenci arama, yeni öğrenci kaydı (kayıt + hesap tek işlemde),
  öğrenci dosyası (transkript, durum, derse kaydetme/çekilme), toplu kayıt onayı/reddi, not düzeltme onayı,
  mezuniyet değerlendirmesi, doğrulama kodlu resmi transkript düzenleme.
- **Yönetici:** üniversite istatistikleri, kullanıcılar ve roller (kilit açma, parola sıfırlama), fakülte/bölüm/
  program/müfredat/ders kataloğu, akademik yıl ve dönemler, şube açma + öğretim üyesi atama + haftalık saatler
  (derslik ve öğretim üyesi çakışması engellenir), sistem ayarları, denetim kaydı ve giriş olayları.
  Yönetici öğrencinin kişisel araçlarını (GNO simülatörü vb.) ve tek tek öğrenci dosyalarını kullanamaz.
- **Herkese açık:** `/Home/Verify` — resmi transkriptin doğrulama kodu ile kontrolü.

## Mimari

- Yığın korunmuştur: SQL Server + ASP.NET Core 8 MVC + Dapper. Değiştirmeyi gerektiren bir sorun yoktu; iş kuralları
  veritabanında olduğu için yeni bir yığın riski artırırdı.
- Uygulama, yalnızca `EXECUTE` ve seçili `SELECT` yetkisi olan `transcript_app` kullanıcısına geçerek çalışır
  (`EXECUTE AS USER … WITH NO REVERT`). Parola özetleri, bildirim/talep/giriş tabloları doğrudan okunamaz.
- Arayüz: harici CSS/JS çerçevesi yok. `wwwroot/css/app.css` (tasarım sistemi), `js/app.js` (tema, diyaloglar, filtre),
  `js/charts.js` (SVG grafikler, veritabanı satırlarından), `js/simulator.js`. Yazı tipleri yerel (Fraunces, Atkinson
  Hyperlegible; OFL lisansları `wwwroot/fonts/licenses`). CSP: satır içi betik yok.
- PDF: QuestPDF (Community lisansı).

### Veritabanı betikleri

| Betik | İçerik |
|---|---|
| 00–07, 08b | Orijinal şema, prosedürler, tetikleyiciler, güvenlik, yapılandırma, denetim kaydı (korundu) |
| 08_demo_data.sql, 09_tests.sql | Orijinal demo verisi ve 134 testlik orijinal paket (testler için korunur) |
| 10_v2_schema.sql | Fakülteler, müfredat, haftalık program, sınav takvimi, kayıt talepleri, bildirimler, resmi transkript talepleri, giriş olayları, hesap kilidi; silme yasağı ve denetim tetikleyicileri. Yeniden çalıştırılabilir. |
| 11_v2_procedures.sql | v2 prosedürleri, fonksiyonlar, görünümler ve yetkiler. Yeniden çalıştırılabilir. |
| 12_v2_demo_data.sql | v2 demo verisi (yalnızca boş veritabanında çalışır) |
| 13_v2_tests.sql | 124 v2 testi: rol ayrımı, yetki, iş kuralları, tüm kayıt yollarında akademik sınırlar, en az yetki, demo veri tutarlılığı |

### v2'de düzeltilen tasarım ve iş kuralı sorunları

- **Rol ayrımı:** Yönetici öğrenci kayıtlarını ve öğrencinin kişisel araçlarını görebiliyordu; artık yalnızca öğrencinin
  kendisi ve kayıt ofisi görebilir (`fn_CanViewStudent`). Hedef GNO aracı yalnızca öğrencinin kendisine aittir.
- **Kayıt:** öğrenci doğrudan kayıt olabiliyordu; onay ayarı açıkken talep → kayıt ofisi onayı akışı zorunlu.
  Saat çakışması, dönemlik AKTS sınırı (kayıtlı + bekleyen), yinelenen talep ve başka dönemde devam eden ders engellenir.
- **Mezuniyet:** önceden yalnızca durum değişiyordu; artık program AKTS'si, asgari GNO (ayar), tüm zorunlu müfredat
  dersleri ve devam eden ders olmaması veritabanında denetlenir.
- **Program yapısı:** müfredat (yarıyıl, zorunlu/seçmeli), fakülte–bölüm ilişkisi, haftalık ders saatleri ve sınav
  takvimi eklendi; derslik ve öğretim üyesi çakışmaları engellenir.
- **Güvenlik:** hatalı girişlerde geçici kilit ve giriş kaydı; ayar değerleri doğrulanır; tarihi veriler silinemez,
  karar verilmiş talepler değiştirilemez; resmi transkript doğrulama koduyla verilir.
- **Resmi transkript:** içerik düzenlendiği anda dondurulur; PDF yalnızca bu kayıttan üretilir (aynı doğrulama kodu = aynı içerik).
- **Oturum açma (v2.2):** her deneme parola denetlenmeden önce atomik olarak sayılır; paralel isteklerle `max_failed_logins` sınırı aşılamaz. Bir öğrencinin aynı anda tek bekleyen resmi transkript talebi olabilir (benzersiz indeks).
- **Çakışmalar:** sınav planlamada öğrenci ve öğretim üyesi, ders programına saat eklemede kayıtlı öğrenciler, öğretim
  üyesi atamada mevcut ders saatleri denetlenir. Tüm kayıt yolları aynı kayıt kurallarından geçer (öğrenci başına kilit).

### Akademik politikalar

| Politika | Davranış |
|---|---|
| Tekrar politikası `LATEST` | Yalnızca **son** tamamlanan deneme sayılır. Ders, son deneme geçer notluysa geçilmiş sayılır; geçip sonra kalan öğrenci dersi, kredisini ve ön koşul hakkını kaybeder. |
| Tekrar politikası `BEST` | **En iyi** deneme sayılır. Denemelerden biri geçer notluysa ders geçilmiştir. |
| Tekrar politikası `ALL` | **Tüm** denemeler GNO'ya girer; denemelerden biri geçer notluysa ders geçilmiştir, kredi bir kez sayılır. |
| Tutarlılık | GNO, ön koşul, kazanılan kredi, müfredat ilerlemesi ve mezuniyet aynı kuralı (`fn_PassedCoursesBy`) kullanır. |
| Politika değişikliği | Yönetici önce etkilenecek öğrenci (ve mezun) sayısını görür; değişiklik ancak bu sayı onaylanınca kaydedilir (`usp_PreviewRepeatPolicyChange`, hata 50107). |
| Mezuniyet kredisi | Yalnızca öğrencinin programının müfredatındaki (Program_Courses) zorunlu ve seçmeli dersler sayılır; müfredat dışı dersler transkriptte görünür ama mezuniyet kredisine girmez. |
| Mezuniyet kaydı | Mezuniyet anındaki GNO, kredi, asgari GNO, tekrar politikası ve transkriptin tamamı `Graduation_Records` tablosunda saklanır; güncellenemez, silinemez. v2.2'den önce mezun olanlar için geriye dönük kayıt üretilmez. |
| Devamsızlık yaptırımı | `attendance_fail_on_limit` açıksa, devamsızlık sınırını aşan öğrenci not kesinleştirilirken en düşük başarısız notu alır (puan bu notun üst sınırına çekilir, gerekçe kaydedilir). **Yeni kurulumda açık**; not verisi bulunan mevcut bir veritabanı yükseltilirken kapalı eklenir ve var olan ayar hiçbir zaman değiştirilmez. |

- Orijinal not ölçeği (AA 90 … DC 60–69.99 = 1.00, FF) **değiştirilmedi**; v1'de belirtildiği gibi örnek bir ölçektir.

## Testler ve doğrulama durumu

Aşağıdakiler bu sürümde **çalıştırıldı ve geçti** (SQL Server 2022, Linux/Docker; .NET 8):

- Orijinal 134 test (`09_tests.sql`) ve ardından v2 yükseltmesinin (10, 11) aynı veri üzerine **iki kez** uygulanması.
- 124 yeni v2 testi (`13_v2_tests.sql`), temiz v2 kurulumu üzerinde.
- 5 yükseltme denetimi (`tools/upgrade_checks.sql`): mevcut veritabanı yükseltilince ayarlar ve geçmiş kayıtlar korunur.
- `dotnet build`: 0 hata, 0 uyarı. Yayımlanmış uygulama Production modunda çalıştırıldı.
- HTTP üzerinden 4 rolün tüm sayfaları (200) ve rol dışı erişimlerin reddi (Denied sayfasına yönlendirme);
  başka öğretim üyesinin şubesine erişim reddi; CSRF belirteci olmadan POST reddi (400).
- Formlar uçtan uca: ders talebi/iptal, resmi transkript talebi, simülatör sunucu doğrulaması, toplu onay/ret
  (notsuz ret engeli), transkript düzenleme + PDF + herkese açık doğrulama, not düzeltme onayı, yeni öğrenci,
  mezuniyet engelleri, puan girişi (tam puan aşımı ve ikinci giriş engeli), kesinleştirme engeli, yoklama
  (gelecek oturum engeli), sınav planlama, kullanıcı oluşturma, ayar doğrulama, derslik çakışması, şube durumu,
  kendi hesabını kilitleme/rol kaldırma engeli, hatalı girişte kilitlenme ve kilit açma.
- Tarayıcıda (Chrome, Playwright) ekran görüntüleriyle: 4 rolün ana ekranları, açık ve koyu tema, 390 px mobil görünüm;
  EN modunda 6 örnek sayfada arayüzde Türkçe metin kalmadığı denetlendi (veri olan adlar hariç). Transkript PDF'i görsel olarak kontrol edildi.
- `tools/setup.ps1`: PowerShell 7 ile Linux üzerinde, Docker'daki SQL Server'a karşı (sqlcmd için test aracı ile)
  hem **güncelleme** yolu (yedek + 10, 11; veri korundu) hem **sıfırdan kurulum** yolu (demo parolası dahil) çalıştırıldı.

**Test edilmedi** (gerçek bir Windows makinesi yoktu):

- `Kurulum.cmd` / `Baslat.cmd` / `Testler.cmd` Windows üzerinde; Windows PowerShell 5.1, Windows kimlik doğrulaması,
  `.\SQLEXPRESS` ve LocalDB algılama, `winget` ile kurulum dalları, `start.ps1` (port seçimi `Get-NetTCPConnection` kullanır).
  Betikler sözdizimi denetiminden geçti; ilk çalıştırmada çıktıyı ve `logs\` klasörünü kontrol edin.
- Safari/Firefox ve ekran okuyucu ile erişilebilirlik testi.

Bilinen sınırlamalar: bildirimler yalnızca uygulama içidir (e-posta gönderilmez); kesinleştirme sırasında öğrenci bazlı
hata ayrıntıları prosedürün İngilizce metniyle gösterilir; ayrı bir xUnit projesi yoktur (testler SQL ve HTTP düzeyindedir).

## Geliştirme

```bash
# Linux/macOS: veritabanı testleri (ayrı TranscriptDB_Test kopyası)
SQLCMD="sqlcmd -S localhost -U sa" tools/run_tests.sh
# uygulamayı geliştirme modunda çalıştırma
cd TranscriptWeb && dotnet run       # http://localhost:5080
dotnet run -- set-password <kullanici>   # tek hesaba parola atama
```

Bağlantı dizesi `appsettings.json` → `ConnectionStrings:TranscriptDb`; kurulum `app\appsettings.Local.json` yazar,
ortam değişkenleri (`ConnectionStrings__TranscriptDb`) her ikisini de geçersiz kılar.
