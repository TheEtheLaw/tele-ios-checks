package com.ethan.home;

/** Stand-in: just the worker pool the phone link uses (the real one is Home's picture work, all Android). */
final class HavenBitmaps {
    static java.util.concurrent.ExecutorService plain(int threads, String name) {
        java.util.concurrent.ThreadPoolExecutor p = new java.util.concurrent.ThreadPoolExecutor(threads, threads, 30, java.util.concurrent.TimeUnit.SECONDS,
                new java.util.concurrent.LinkedBlockingQueue<>(), r -> {
            Thread t = new Thread(r, name);
            t.setDaemon(true);
            return t;
        });
        p.allowCoreThreadTimeOut(true);
        return p;
    }
}
