# Ders seçimi ve danışman onayı

**Gösterim süresi yaklaşık 90 saniye.** Normal pencerede öğrenci, gizli pencerede danışman hesabını açın. Aynı tarayıcıda iki normal sekme aynı oturumu paylaşır. Her iki pencerede de OBS.cmd ile açılan adresi kullanın.

| Süre | Hesap ve ekran | Yapılacak işlem | Beklenen sonuç |
| --- | --- | --- | --- |
| 0–20 sn | nova.13 · Akademik merkez → Dönem ders seçimi | Aşağıdaki Ders seçimi bölümünde N1101 / A ve N1102 / A için ayrı ayrı **Dersi seç** düğmesine basın. Şube değişimi alanını boş bırakın. | İki ders toplam 12 AKTS eder. İkisi de pazartesi 09.00–11.00 arasındadır. Saat çakışması ve 15 AKTS altı yük uyarıları gönderimi engellemez. |
| 20–35 sn | nova.13 · Dönem ders seçimi | **Ders seçimini danışman onayına gönder** düğmesine basın. | Durum **Bekliyor** olur. Kontenjan geçici olarak tutulur. Henüz kesin ders kaydı yoktur. |
| 35–65 sn | mentor.1 · Akademik merkez → Genel bakış | Öğrenciler ve programlar bölümünü yenileyin. **NV100013** ile arayın. Emre Tuna 13 bağlantısını açın ve ders kayıt talebini inceleyin. **Onayla** düğmesine basın. | Danışman tek işlemle iki dersi onaylar. **İade et** veya **Reddet** seçilirse boş olmayan bir gerekçe zorunludur. |
| 65–90 sn | nova.13 · Akademik merkez | Sayfayı yenileyin. **Dönem ders seçimi → Mevcut kayıtlar** ve **Not ve devam → Haftalık ders programı** bölümlerini gösterin. | İki ders de kayıtlıdır ve aynı saatte programda görünür. |

**Sunumda söylenebilecek kısa açıklama**

“Öğrenci iki ders seçti. Saat çakışmasını sistem uyarı olarak gösteriyor ve kararı öğrenciyle danışmana bırakıyor. Ders kayıt talebi gönderilince kontenjan geçici olarak tutuluyor. Danışman onayıyla iki ders birlikte kesinleşiyor ve haftalık programa yansıyor.”

## Kontenjan gösterimi (nova.14 ile)

| Ders | Kontenjan | Beklenen sonuç |
| --- | --- | --- |
| N1103 / B | 32/40 dolu, 8 yer var | **Dersi seç** çalışır. |
| N1104 / B | 30/30 dolu | Listede görünür, düğme pasiftir ve “Kontenjan dolu: bu şube şu anda seçilemez.” yazar. |
| N1105 / B | 39/40 dolu, 1 yer var | Seçilebilir. Bir talep gönderilince başkası seçemez. |

Son yeri göstermek için nova.14 ile N1105 / B’yi seçip gönderin, sonra nova.15 ile aynı dersin dolu göründüğünü gösterin.

## İade et ile Reddet arasındaki fark

| Karar | Talebe ne olur? | Öğrenci ne yapabilir? | Ortak kurallar |
| --- | --- | --- | --- |
| **İade et** | Talep **İade edildi** durumuna geçer ve öğrenciye geri döner. | Dersleri ekleyip çıkarabilir ve **Ders seçimini danışman onayına gönder** ile yeniden gönderebilir. Yeniden gönderimde kontenjan, ön koşul, AKTS ve tarih kuralları tekrar denetlenir. | Gerekçe zorunludur. Boşluktan oluşan gerekçe arayüzde, sunucuda ve veritabanında reddedilir. Kesin ders kaydı oluşmaz, tutulan kontenjan bırakılır, gerekçe öğrenciye bildirim ve talep kartında gösterilir, karar geçmişi `obs.BasketDecision` tablosunda saklanır. |
| **Reddet** | Talep **Reddedildi** durumunda kalıcı olarak kapanır. | Bu talebi düzenleyemez veya yeniden gönderemez. **Dersi seç** ile yeni bir ders kayıt talebi başlatabilir. | Aynı kurallar geçerlidir. |

Yalnızca öğrenciye atanmış danışman karar verebilir. Öğrenci kendi talebini onaylayamaz. Aynı talebe ikinci bir karar verilmek istenirse işlem reddedilir.

## Prova ve sunum hesaplarını ayırın

- Prova için **nova.14 / NV100014 / mentor.2**, sunum için **nova.13 / NV100013 / mentor.1** kullanabilirsiniz. İlk veri setinde her ikisi de aynı programdaki yeni öğrencilerdir.
- **Bekliyor** durumundaki ders kayıt talebini öğrenci **Geri çek** ile geri alabilir. Onay gerçek kayıt oluşturur. Gösterimi yinelemek için diğer hesabı kullanın.
- İlk kurulumdaki 2026 güz kayıt ve ekle/bırak aralıkları 23 Aralık 2026 saat 00.00'da kapanır. Bu tarihten sonraki gösterimler için yönetici hesabıyla **Akademik merkez → Takvim ve derslik** ekranında dönem ve varsa şube tarihlerini kontrol edin.
- **Onayla** düğmesi görünmüyorsa ekranı yenileyin. Öğrencinin ders seçimini gönderdiğini, danışman eşleşmesini ve karar süresini kontrol edin. Süre normalde 24 saattir ve ilgili işlem aralığını aşamaz.
