package com.ethan.home;

import com.ethan.link.PhoneWire;
import com.ethan.link.ScreenWire;

import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;

/**
 * A phone's screen ("Show my screen") as the stand-in TV takes it: what comes is kept in a folder (the pictures as they came, their moments, the
 * sound), and how it goes is told at /state. At the 45th picture it asks for a whole one, as a TV does that has lost its place.
 */
final class StandInScreen {
    private final File dir;
    private int turn;
    private ScreenWire.Out out;
    /** How the last one went. */
    private final JSONObject now = new JSONObject();

    StandInScreen(File dir) {
        this.dir = dir;
    }

    synchronized JSONObject state() {
        return new JSONObject(now.toString());
    }

    private synchronized void put(String k, Object v) {
        now.put(k, v);
    }

    /** Closed on the TV, or fewer bits a second wanted. */
    synchronized void say(int type, int bits) {
        try {
            if (out == null) return;
            byte[] b = ByteBuffer.allocate(4).putInt(bits).array();
            if (type == ScreenWire.SLOWER) out.part(type, 0, null, b, 0, 4);
            else out.part(type, 0, null);
        } catch (IOException ignored) { }
    }

    synchronized JSONObject open(byte[] pair, JSONObject asked, int w, int h, boolean hevc) {
        try {
            ServerSocket server = new ServerSocket(0);
            String mine = PhoneWire.nonce(), theirs = asked.optString("nonce");
            byte[] up = ScreenWire.key(pair, theirs, mine, true), down = ScreenWire.key(pair, theirs, mine, false);
            for (String k : new java.util.ArrayList<>(now.keySet())) now.remove(k);
            now.put("turn", ++turn).put("kind", asked.optString("kind")).put("pictures", 0).put("packets", 0).put("here", 0).put("wholes", 0).put("sizes", "").put("end", "");
            int n = turn;
            new Thread(() -> {
                try {
                    take(server, up, down, n);
                } catch (Exception e) {
                    put("end", e.getClass().getSimpleName() + ": " + e.getMessage());
                }
            }, "stand-in-screen").start();
            return PhoneServer.obj("nonce", mine).put("ok", true).put("v", 1).put("port", server.getLocalPort()).put("w", w).put("h", h).put("fps", 60).put("hevc", hevc);
        } catch (IOException e) {
            return null;
        }
    }

    private void take(ServerSocket server, byte[] up, byte[] down, int turn) throws IOException {
        server.setSoTimeout(15_000);
        Socket p = server.accept();
        server.close();
        p.setTcpNoDelay(true);
        p.setSoTimeout(12_000);
        dir.mkdirs();
        ScreenWire.In in = new ScreenWire.In(new BufferedInputStream(p.getInputStream(), 128 << 10), up);
        synchronized (this) {
            out = new ScreenWire.Out(p.getOutputStream(), down);
        }
        PrintWriter times = new PrintWriter(new File(dir, turn + "-times.txt"), "UTF-8");
        OutputStream pictures = null, sound = new BufferedOutputStream(new FileOutputStream(new File(dir, turn + "-sound.pcm")));
        int kind = 0, n = 0, packets = 0, here = 0, wholes = 0;
        StringBuilder sizes = new StringBuilder();
        boolean asked = false;
        try {
            while (true) {
                ScreenWire.Part x = in.next();
                switch (x.type) {
                    case ScreenWire.START: {
                        ByteBuffer b = ByteBuffer.wrap(x.b, x.off, x.n);
                        int codec = b.get(), w = b.getShort() & 0xffff, h = b.getShort() & 0xffff;
                        if (pictures != null) pictures.close();
                        pictures = new BufferedOutputStream(new FileOutputStream(new File(dir, turn + "-" + ++kind + (codec == 2 ? ".h265" : ".h264"))));
                        pictures.write(x.b, x.off + 5, x.n - 5);
                        times.println("start " + kind + " " + codec + " " + w + " " + h);
                        sizes.append(sizes.length() > 0 ? ", " : "").append(w).append("x").append(h).append(codec == 2 ? " HEVC" : " H.264");
                        put("sizes", sizes.toString());
                        break;
                    }
                    case ScreenWire.PICTURE:
                        if (n++ == 0) say(ScreenWire.SEEN, 0);
                        if (x.b[x.off] == 1) put("wholes", ++wholes);
                        pictures.write(x.b, x.off + 1, x.n - 1);
                        times.println("picture " + kind + " " + x.atUs + " " + (x.n - 1) + " " + x.b[x.off]);
                        put("pictures", n);
                        if (n == 45 && !asked) {
                            asked = true;
                            say(ScreenWire.WHOLE, 0);
                        }
                        break;
                    case ScreenWire.SOUND: {
                        ByteBuffer b = ByteBuffer.wrap(x.b, x.off, x.n);
                        put("sound", b.get() + " " + b.getInt() + " " + b.getShort());
                        break;
                    }
                    case ScreenWire.PACKET:
                        sound.write(x.b, x.off, x.n);
                        times.println("packet " + x.atUs + " " + x.n);
                        put("packets", ++packets);
                        break;
                    case ScreenWire.RESTS:
                        put("rests", (int) x.b[x.off]);
                        break;
                    case ScreenWire.HERE:
                        put("here", ++here);
                        break;
                    case ScreenWire.BYE:
                        put("end", "bye");
                        throw new EOFException();
                    default:
                }
            }
        } catch (IOException e) {
            if (!"bye".equals(state().optString("end"))) put("end", e.getClass().getSimpleName());
        } finally {
            synchronized (this) {
                out = null;
            }
            if (pictures != null) pictures.close();
            sound.close();
            times.close();
            p.close();
        }
    }
}
