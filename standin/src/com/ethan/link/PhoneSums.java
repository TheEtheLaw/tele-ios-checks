package com.ethan.link;

import java.math.BigInteger;

/**
 * (Home 4.59) Another way to the pairing's long sums ({@link PhoneWire}'s points, many times over), where Java's own are slow: Home's apps
 * on the Samsung TV set one. Null (Android, the phone, the tests): PhoneWire does them itself.
 */
public final class PhoneSums {
    public interface Mul {
        /** {@code k} times the point {@code p} on P-256; null: it can't. */
        BigInteger[] mul(BigInteger k, BigInteger[] p);
    }

    public static volatile Mul other;

    private PhoneSums() { }
}
