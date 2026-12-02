# Bulgu 4: Yönetici olmayan SQL login'e güvenli geçiş planı

**Durum:** yalnızca plan. Bu dosyadaki hiçbir komut çalıştırılmadı. Kod ve veritabanı değişmedi.

## Bugünkü durum

- Uygulama bağlantıyı **sizin Windows hesabınızla** açıyor. Bu hesap SQL Server'da `sysadmin`.
- Bağlantı açılır açılmaz `EXECUTE AS USER = N'transcript_app' WITH NO REVERT` çalışıyor. Bundan sonra o bağlantıdaki her komut yalnızca `app_service` rolünün yetkileriyle çalışıyor (`Data/Db.cs`). Açılıştaki kontrol de etkin kimlik sysadmin ya da db_owner ise uygulamayı durduruyor.
- **Kalan risk:** `EXECUTE AS` komutundan önceki kısa anda bağlantı sysadmin. Uygulama süreci ele geçirilirse (kod çalıştırma, bağımlılık açığı), saldırgan aynı Windows kimliğiyle yeni bir bağlantı açıp sunucunun tamamını yönetebilir.

## Hedef

- Uygulama, kendi **yönetici olmayan Windows hesabıyla** çalışacak.
- Bu hesabın SQL Server'da tek bir login'i olacak. Login'in hiçbir sunucu rolü olmayacak.
- TranscriptDB'de yalnızca `app_service` rolünün üyesi olacak.
- Bu yapıda `EXECUTE AS` gerekmez. Connection pooling yeniden açılabilir. Açılıştaki sysadmin/db_owner kontrolü aynen kalır.

## Adımlar

### 1. Windows hesabı (siz yaparsınız, yönetici gerekir)

- Yerel standart kullanıcı oluşturun, ör. `svc_transcriptweb`. Hesap Administrators grubunda olmamalı.
- Güçlü bir şifre verin ve şifre yöneticisinde saklayın. Şifre hiçbir dosyaya yazılmaz.
- Bu hesaba uygulama klasöründe yalnızca **okuma** yetkisi verin.

### 2. SQL Server login'i ve veritabanı kullanıcısı (onayınızla, sunucu seviyesinde değişiklik)

Aşağıdaki script yalnızca yeni nesneler ekler. Mevcut tablo, veri, rol veya yetkileri değiştirmez; DROP içermez.

```sql
-- ÇALIŞTIRMADAN ÖNCE gözden geçirin. <MAKINE> yerine bilgisayar adını yazın.
USE master;
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'<MAKINE>\svc_transcriptweb')
    CREATE LOGIN [<MAKINE>\svc_transcriptweb] FROM WINDOWS WITH DEFAULT_DATABASE = TranscriptDB;

USE TranscriptDB;
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'svc_transcriptweb')
    CREATE USER svc_transcriptweb FOR LOGIN [<MAKINE>\svc_transcriptweb];
IF IS_ROLEMEMBER(N'app_service', N'svc_transcriptweb') = 0
    ALTER ROLE app_service ADD MEMBER svc_transcriptweb;
```

Not: `transcript_app` bir *login'siz* kullanıcı olduğu için bir login'e bağlanamaz. Bu yüzden aynı role üye olan yeni bir kullanıcı ekliyoruz. Yetkiler birebir aynı olur, çünkü hepsi `app_service` rolünden gelir.

### 3. Uygulama yapılandırması (küçük bir kod değişikliği gerekir)

- `Database:ImpersonateUser` değerini boşaltın. Bunu `appsettings.Production.json` içinde `"Database": { "ImpersonateUser": "" }` ile yapın. Windows'ta boş ortam değişkeni silinmiş sayılır, bu yüzden o yol işe yaramaz.
  - Böylece `EXECUTE AS` çalışmaz ve pooling yeniden açılır.
- **Kod değişikliği:** `_Layout.cshtml` şu an impersonation yoksa uyarı gösteriyor. Bu uyarı, açılışta doğrulanan kısıtlı kimliğe göre gösterilecek şekilde değiştirilmeli. Küçük ve ayrı bir değişiklik; geçiş onaylanınca yapılır.
- `Database:RequireRestrictedUser` `true` kalsın. Yanlış hesapla başlatılırsa uygulama açılmaz.
- Bağlantı dizesi aynı kalır: Windows Authentication, şifre yok.

### 4. Uygulamayı bu hesapla çalıştırma

- **Deneme için:** `runas /user:<MAKINE>\svc_transcriptweb "dotnet TranscriptWeb.dll --urls http://localhost:5080"`. Şifreyi runas siz girersiniz.
- **Kalıcı çalıştırma için iki seçenek:**
  - IIS uygulama havuzu kimliği bu hesap olur.
  - Ya da Windows Service olarak "Log on as" bu hesap seçilir.
- **Bilinen etki:** ASP.NET Data Protection anahtarları yeni hesabın profiline yazılır. Geçişten sonra herkes bir kez yeniden giriş yapar.

### 5. Doğrulama (salt okunur)

- Açılış logunda şu satır görünmeli: `Database identity: svc_transcriptweb (restricted)`.
- SQL'de şu sorgu çalıştırılır:

  ```sql
  SELECT login_name, nt_user_name
  FROM sys.dm_exec_sessions
  WHERE program_name = 'TranscriptWeb';
  ```

  Sonuçta login `<MAKINE>\svc_transcriptweb` olmalı.
- Aynı hesapla `IS_SRVROLEMEMBER('sysadmin') = 0` ve `IS_MEMBER('db_owner') = 0` olmalı. Yetki kontrol sorguları denetimdekiyle aynı sonucu vermeli: yazılabilir tablo 0 ve `Users` okunamıyor.
- Duman testi: giriş, öğrenci paneli, eğitmen not girişi, registrar onayı ve admin ekranları.

### 6. Geri dönüş planı

- Uygulamayı yine kendi hesabınızla başlatın ve `Database:ImpersonateUser=transcript_app` ayarını geri koyun. Bugünkü duruma dönülmüş olur.
- Yeni login ve kullanıcı zararsızdır, isterseniz kalabilir. Kaldırmak ayrı bir onay gerektirir.

## Bu planın kapsamadıkları

- **HTTPS ve sertifika:** ayrı bir orta seviye bulgu (6).
- **SQL Server servis hesabı ve sunucu güçlendirme:** bu projenin kapsamı dışında.
