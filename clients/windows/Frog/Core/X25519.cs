using System.Numerics;
using System.Security.Cryptography;

namespace Frog.Core;

/// <summary>
/// 零依赖纯 C# RFC 7748 Curve25519 (X25519) 密钥协商实现，与 Go `crypto/ecdh` 和 Apple `CryptoKit` 字节级互通。
/// </summary>
public static class X25519
{
    private static readonly BigInteger P = (BigInteger.One << 255) - 19;
    private static readonly BigInteger A24 = 121665;
    private static readonly byte[] BasePoint = BuildBasePoint();

    private static byte[] BuildBasePoint()
    {
        var b = new byte[32];
        b[0] = 9;
        return b;
    }

    public static (byte[] PrivateKey, byte[] PublicKey) GenerateKeyPair()
    {
        var priv = RandomNumberGenerator.GetBytes(32);
        var pub = ScalarMult(priv, BasePoint);
        return (priv, pub);
    }

    public static byte[] GetPublicKey(ReadOnlySpan<byte> privateKey) =>
        ScalarMult(privateKey, BasePoint);

    public static byte[] ScalarMult(ReadOnlySpan<byte> scalar, ReadOnlySpan<byte> uCoord)
    {
        if (scalar.Length != 32) throw new ArgumentException("X25519 scalar must be 32 bytes", nameof(scalar));
        if (uCoord.Length != 32) throw new ArgumentException("X25519 u-coordinate must be 32 bytes", nameof(uCoord));

        Span<byte> kBytes = stackalloc byte[32];
        scalar.CopyTo(kBytes);
        // RFC 7748 Section 5 clamping
        kBytes[0] &= 248;
        kBytes[31] &= 127;
        kBytes[31] |= 64;

        Span<byte> uBytes = stackalloc byte[32];
        uCoord.CopyTo(uBytes);
        uBytes[31] &= 127;

        var k = new BigInteger(kBytes, isUnsigned: true, isBigEndian: false);
        var x1 = Mod(new BigInteger(uBytes, isUnsigned: true, isBigEndian: false));

        BigInteger x2 = BigInteger.One;
        BigInteger z2 = BigInteger.Zero;
        BigInteger x3 = x1;
        BigInteger z3 = BigInteger.One;
        int swap = 0;

        for (int t = 254; t >= 0; t--)
        {
            int kt = ((k >> t) & BigInteger.One).IsZero ? 0 : 1;
            swap ^= kt;
            if (swap != 0)
            {
                (x2, x3) = (x3, x2);
                (z2, z3) = (z3, z2);
            }
            swap = kt;

            var a = Mod(x2 + z2);
            var aa = Mod(a * a);
            var b = Mod(x2 - z2);
            var bb = Mod(b * b);
            var e = Mod(aa - bb);
            var c = Mod(x3 + z3);
            var d = Mod(x3 - z3);
            var da = Mod(d * a);
            var cb = Mod(c * b);

            var sum = Mod(da + cb);
            x3 = Mod(sum * sum);
            var diff = Mod(da - cb);
            z3 = Mod(x1 * Mod(diff * diff));
            x2 = Mod(aa * bb);
            z2 = Mod(e * Mod(aa + Mod(A24 * e)));
        }

        if (swap != 0)
        {
            (x2, x3) = (x3, x2);
            (z2, z3) = (z3, z2);
        }

        var z2Inv = BigInteger.ModPow(z2, P - 2, P);
        var result = Mod(x2 * z2Inv);

        var outBytes = new byte[32];
        var raw = result.ToByteArray(isUnsigned: true, isBigEndian: false);
        Array.Copy(raw, 0, outBytes, 0, Math.Min(raw.Length, 32));
        return outBytes;
    }

    private static BigInteger Mod(BigInteger v)
    {
        var r = v % P;
        return r.Sign < 0 ? r + P : r;
    }
}
