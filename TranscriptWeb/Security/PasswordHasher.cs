using System.Security.Cryptography;
using System.Text;

namespace TranscriptWeb.Security;

/// <summary>
/// Password verifier stored in Users.password_hash (VARBINARY(256)); plaintext never reaches SQL Server (D3).
/// Format: "PB2" | iterations (4 bytes, big endian) | salt (16) | PBKDF2-HMAC-SHA256 (32) = 55 bytes.
/// The demo data's placeholder verifiers never match, so those accounts need a password first
/// (dotnet run -- set-password &lt;username&gt;).
/// </summary>
public static class PasswordHasher
{
    private static readonly byte[] Prefix = "PB2"u8.ToArray();
    public const int Iterations = 600_000;
    private const int SaltSize = 16, KeySize = 32, Length = 3 + 4 + SaltSize + KeySize;

    // Used when the username does not exist, so the response time does not reveal valid usernames.
    public static readonly byte[] Dummy = Build(Iterations, new byte[SaltSize], new byte[KeySize]);

    public static byte[] Hash(string password)
    {
        var salt = RandomNumberGenerator.GetBytes(SaltSize);
        var key = Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, Iterations, HashAlgorithmName.SHA256, KeySize);
        return Build(Iterations, salt, key);
    }

    public static bool Verify(string password, byte[]? stored)
    {
        if (stored is null || stored.Length != Length || !stored.AsSpan(0, 3).SequenceEqual(Prefix)) return false;
        int iterations = (stored[3] << 24) | (stored[4] << 16) | (stored[5] << 8) | stored[6];
        if (iterations <= 0) return false;
        var salt = stored.AsSpan(7, SaltSize).ToArray();
        var key = Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, iterations, HashAlgorithmName.SHA256, KeySize);
        return CryptographicOperations.FixedTimeEquals(key, stored.AsSpan(7 + SaltSize, KeySize));
    }

    private static byte[] Build(int iterations, byte[] salt, byte[] key)
    {
        var result = new byte[Length];
        Prefix.CopyTo(result, 0);
        result[3] = (byte)(iterations >> 24); result[4] = (byte)(iterations >> 16);
        result[5] = (byte)(iterations >> 8); result[6] = (byte)iterations;
        salt.CopyTo(result, 7);
        key.CopyTo(result, 7 + SaltSize);
        return result;
    }
}
