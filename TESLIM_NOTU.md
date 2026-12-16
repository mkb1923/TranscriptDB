# SmartScript OBS v3 · Final teslim paketi (v2: kontenjan demosu)

COME301 Grup 9 · 15 Aralık 2026

## İçerik

| Klasör / dosya | Açıklama |
| --- | --- |
| `SmartScript_OBS_v3/` | Proje: ASP.NET Core 8 MVC kaynak kodu, numaralı SQL betikleri (00–13), `migrations/001–014`, prosedür/tetikleyici/görünüm/fonksiyonlar, `demo/University.sql`, `09_tests.sql`, `13_v2_tests.sql`, `tests/decisions.sql` (yeni), tarayıcı ve uygulama testleri, `.cmd` başlatıcıları, `tools/` betikleri ve yapılandırma şablonları. Kurulum ve çalıştırma: `SmartScript_OBS_v3/README.md`. |
| `Belgeler/COME301_Group9_Phase1_Report.docx` | Phase 1 raporu, değiştirilmedi. SHA-256: `1327f87d47071372b9a38ad4caa1a820d233b24d8be2215363afa4b6aa903f48` |
| `Belgeler/Test_Dokumani_COME301_Grup9_OBS_v3.docx` | Güncellenmiş test dokümanı |
| `Belgeler/SmartScript_OBS_v3_Presentation.pptx` | Güncellenmiş sunum (11 slayt) |
| `Belgeler/smartscript-logo.png` | Özgün SmartScript logosu (Flask v0 paketinden, değiştirilmedi). SHA-256: `4a82752bf48073cea50682fab6a6e88c53b10a1e528bcda6cb1bf0f9f84061c7` |
| `Test_Kayitlari/run-2026-12-15/` | 15 Aralık 2026 test çıktıları, senaryo 1.3/6.4 kanıt PDF'leri ve Linux test betikleri (`linux-harness/`) |
| `Test_Kayitlari/run-2026-12-15-kontenjan/` | Kontenjan demosu güncellemesinin test çıktıları |
| `SHA256SUMS.txt` | Paketteki her dosyanın SHA-256 değeri |

## Hızlı başlangıç (Windows)

1. `SmartScript_OBS_v3` klasörünü yazılabilir bir yere çıkarın. SQL Server LocalDB, .NET 8 SDK, Node.js ve Edge kurulu olmalı.
2. Demo: `OBS.cmd`. Testler: `Testler.cmd -SqlOnly` (134 + 124 + 34 SQL kontrolü), `Dogrula.cmd`, `Prova.cmd`, `Roller.cmd`.

## 15 Aralık 2026 sonuçları

| Kontrol | Sonuç |
| --- | --- |
| 09_tests.sql | 134 / 134 |
| 13_v2_tests.sql | 124 / 124 |
| tests/decisions.sql (yeni) | 34 / 34 |
| Offline | 49 / 49 |
| Release build | 0 uyarı, 0 hata |
| Render + QR | 34 / 34, QR geçti |
| Tarayıcı (4 rol, portal, İade/Ret akışı) | geçti |
| Senaryo 1.3 ve 6.4 | geçti (ayrı izole veritabanları) |
| Özgün 31 senaryo / yeni 8 senaryo | 31 / 31, 8 / 8 |
| Prova (yedek, geri yükleme, geçişler iki kez, 13 geçmiş özeti) | geçti |
| Roller (canlı rol kontrolü) | 7 / 9 hesap; registrar girişi betiğin 8 sn sınırını aştı, değişiklik öncesi sürümde de aynı |

Testler Linux üzerinde SQL Server 2022 ve Chrome ile çalıştırıldı. `.cmd` dosyaları Windows gerektirdiği için doğrudan çalıştırılamadı; aynı PowerShell betikleri ve test dosyaları kullanıldı. Ayrıntılar: `SmartScript_OBS_v3/docs/verification.md`.

## v2 güncellemesi: kontenjan demosu

`demo/University_Quota.sql` üç mevcut Güz 2026 şubesini ayarlar: **N1103/B** 32/40 (müsait), **N1104/B** 30/30 (dolu), **N1105/B** 39/40 (son yer). Sunum hesabı **nova.14** (nova.15 ikinci öğrenci). Sonuçlar: 134/134, 124/124, 34/34, yeni quota.sql 12/12, offline 49/49, build 0 hata, render 34/34, tarayıcı kontenjan testi ve eşzamanlı son kontenjan geçti. Ayrıntı: `SmartScript_OBS_v3/README.md`.
