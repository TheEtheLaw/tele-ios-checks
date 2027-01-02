package com.ethan.home;

import com.ethan.homeremote.StandInRemote;
import com.ethan.link.PhoneWire;
import com.sun.net.httpserver.HttpServer;

import org.json.JSONArray;
import org.json.JSONObject;

import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import javax.imageio.ImageIO;

/**
 * A stand-in TV for the iPhone app's tests: Home's own end of the phone link (its PhoneServer, as it runs on the TVs) and
 * a pretend Android TV remote service. What a test needs to see or do it asks at /state and /do on the control port.
 * StandIn NAME LINKPORT PAIRPORT REMOTEPORT CONTROLPORT [plain] (plain: no TLS on the remote's ports, for Linux).
 */
public final class StandIn implements PhoneServer.Tv {
    private final String name, id = PhoneWire.newId();
    private volatile String code = "";
    private volatile boolean typing, remote;
    private final List<String> opened = new ArrayList<>(), log = new ArrayList<>();
    private Collection<PhoneServer.Phone> phones = new ArrayList<>();
    /** Its films (made up; their pictures in films/), what's on (-1: nothing) and where it is. */
    private static final String[][] FILMS = {{"The Quiet Orchard", "orchard"}, {"Low Tide Radio", "radio"}, {"Nine Lanterns", "lanterns"}, {"The Last Ferry North", "ferry"},
            {"Orbit Street", "orbit"}, {"Paper Harbor", "harbor"}, {"A Map of Rain", "rain"}, {"Saltwater Postcards", "postcards"}};
    private static final long LENGTH = 7_440_000;
    private static File films = new File("films");
    private volatile int film = -1;
    private volatile long at, since;
    private volatile boolean paused, asleep, old, samsung;
    private volatile int arts;

    private StandIn(String name) {
        this.name = name;
    }

    private long at() {
        return paused ? at : Math.min(LENGTH, at + System.currentTimeMillis() - since);
    }

    private void play(int i, long from) {
        film = i;
        at = from;
        since = System.currentTimeMillis();
        paused = false;
    }

    /** What the remote's keys do to what's on. */
    private synchronized void key(int k) {
        if (k == 85 && film >= 0) {
            at = at();
            since = System.currentTimeMillis();
            paused = !paused;
        } else if ((k == 89 || k == 90) && film >= 0) {
            at = Math.max(0, at() + (k == 89 ? -30_000 : 30_000));
            since = System.currentTimeMillis();
        } else if (k == 3 || k == 4) {
            film = -1;
        } else if (k == 26) {
            asleep = !asleep;
        }
    }

    public JSONObject now() {
        if (old) throw new IllegalStateException("a TV from before 4.66");
        if (asleep) return PhoneServer.obj("what", "none").put("asleep", true);
        if (film < 0) return PhoneNow.none().json(null);
        return new PhoneNow(film == 1 ? PhoneNow.SHOW : PhoneNow.FILM).named(FILMS[film][0], film == 1 ? "Season 1, episode 4" : "").place(at(), LENGTH, paused, true)
                .json(PhoneNow.number(FILMS[film][1]));
    }

    private volatile boolean game;
    private volatile int left = 22, shelves;

    public JSONObject shelf() {
        if (old) throw new IllegalStateException("a TV from before 4.66");
        JSONArray watching = new JSONArray(), tonight = new JSONArray();
        synchronized (this) {
            shelves++;
        }
        if (game) watching.put(PhoneServer.obj("id", "l:00000000000000a3", "title", "Herons at Lanterns", "line", "Live, 12 channels", "art", PhoneNow.number(FILMS[2][1])).put("live", true)); // (4.71)
        for (int i = 0; i < FILMS.length; i++) {
            JSONObject o = PhoneServer.obj("id", (i < 2 ? "cw:" : "t:") + "tt000000" + i + ":movie", "title", FILMS[i][0], "line", i == 0 ? "1 h " + left + " min left" : i == 1 ? "Season 1, episode 4, 18 min left" : "2026");
            o.put("art", PhoneNow.number(FILMS[i][1]));
            if (i < 2) o.put("done", i == 0 ? 34 : 62);
            else o.put("why", new String[]{"New to stream", "Because you watched The Quiet Orchard", "Highly rated", "The Criterion Collection"}[i % 4]); // (4.79)
            (i < 2 ? watching : tonight).put(o);
        }
        return new JSONObject().put("rows", new JSONArray().put(new JSONObject().put("name", "Continue watching").put("kind", "wide").put("items", watching))
                .put(new JSONObject().put("name", "For you").put("kind", "poster").put("items", tonight)));
    }

    public byte[] art(String number, int w, int h) {
        for (String[] f : FILMS) {
            if (!PhoneNow.number(f[1]).equals(number)) continue;
            try {
                BufferedImage b = ImageIO.read(new File(films, f[1] + ".jpg")), o = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
                double k = Math.max(w / (double) b.getWidth(), h / (double) b.getHeight());
                int bw = (int) Math.ceil(b.getWidth() * k), bh = (int) Math.ceil(b.getHeight() * k);
                Graphics2D g = o.createGraphics();
                g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
                g.drawImage(b, (w - bw) / 2, (h - bh) / 2, bw, bh, null);
                g.dispose();
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                ImageIO.write(o, "jpg", out);
                arts++;
                return out.toByteArray();
            } catch (java.io.IOException e) {
                return null;
            }
        }
        return null;
    }

    public String kind() { return samsung ? "" : "box"; }

    private static JSONObject item(int i) {
        return PhoneServer.obj("id", "t:tt000000" + i + (i == 1 ? ":series" : ":movie"), "title", FILMS[i][0], "line", String.valueOf(2024 - i), "art", PhoneNow.number(FILMS[i][1]));
    }

    /** (4.69) Its search: the films by name, the radio (a show), two videos and two channels for any words ("nothing": none). */
    public JSONObject find(String words, String part, boolean only, int from) {
        if (old) return null; // a TV from before 4.69: it isn't there
        synchronized (this) {
            opened.add("find " + part + (only ? "+" : "") + " " + words + (from > 0 ? " from " + from : ""));
        }
        if ("tube".equals(part) && words.contains("endless")) return endless(words, from);
        String w = words.toLowerCase();
        JSONArray rows = new JSONArray(), films = new JSONArray(), shows = new JSONArray(), more = new JSONArray();
        if (w.contains("slow")) {
            try {
                Thread.sleep("tube".equals(part) ? 4000 : 1200);
            } catch (InterruptedException ignored) { }
        }
        for (int i = 0; "titles".equals(part) && i < FILMS.length; i++) if (FILMS[i][0].toLowerCase().contains(w)) (i == 1 ? shows : films).put(item(i));
        if (films.length() > 0) rows.put(new JSONObject().put("name", "Movies").put("kind", "poster").put("items", films));
        if (shows.length() > 0) rows.put(new JSONObject().put("name", "Shows").put("kind", "poster").put("items", shows));
        if ("tube".equals(part) && !w.contains("nothing")) {
            for (int i = 0; i < (only ? 6 : 2); i++) more.put(PhoneServer.obj("id", "v:abcdefghij" + i, "title", "How " + words + " is made, part " + (i + 1), "line", "The Workshop, 2 years ago",
                    "length", i + "4:02", "art", PhoneNow.number(FILMS[(i + 3) % 8][1])));
            rows.put(new JSONObject().put("name", "Tube").put("kind", "video").put("items", more));
        }
        if ("live".equals(part) && !w.contains("nothing")) {
            more.put(PhoneServer.obj("id", "l:00000000000000a1", "title", "The " + words + " hour", "line", "Channel Five", "left", "22 min left").put("live", true));
            rows.put(new JSONObject().put("name", "On now").put("kind", "channel").put("items", more));
            rows.put(new JSONObject().put("name", "Channels").put("kind", "channel").put("items", new JSONArray().put(PhoneServer.obj("id", "l:00000000000000a2", "title", "Harbor News", "line", "Morning ferry report").put("live", true))));
        }
        return new JSONObject().put("rows", rows);
    }

    /** (4.85) Tube's videos for "endless" words: 95 of them, 20 at a time ("next": how many the phone has with these); "broken": none after 40, once. */
    private boolean broke;

    private JSONObject endless(String words, int from) {
        if (words.contains("broken") && from == 40 && !broke) {
            broke = true;
            return new JSONObject().put("rows", new JSONArray()).put("down", true);
        }
        JSONArray items = new JSONArray();
        int to = Math.min(95, from + 20);
        for (int i = from; i < to; i++) items.put(PhoneServer.obj("id", String.format("v:endless%04d", i), "title", "Lake crossing number " + (i + 1) + (i % 3 == 0 ? ", the long way round by the old mill" : ""),
                "line", "The Workshop, " + (i + 2) + "K views, 2 years ago", "by", "The Workshop", "length", (i % 50 + 1) + ":02", "art", PhoneNow.number(FILMS[i % 8][1])));
        JSONObject r = new JSONObject().put("name", "Tube").put("kind", "video").put("items", items);
        if (to < 95) r.put("next", to);
        return new JSONObject().put("rows", items.length() == 0 ? new JSONArray() : new JSONArray().put(r));
    }

    public JSONObject title(String id, int season) {
        if (old) return null;
        String[] i = PhoneNow.item(id);
        int n = i == null ? -1 : Integer.parseInt(i[1].substring(2));
        if (n < 0 || n >= FILMS.length) return null;
        JSONObject o = item(n);
        JSONArray like = new JSONArray(), eps = new JSONArray();
        for (int k = 1; k < FILMS.length; k++) like.put(item((n + k) % FILMS.length));
        o.put("facts", new JSONArray().put(String.valueOf(2024 - n)).put(n == 1 ? "2 seasons" : "2 h 4 min").put("Drama")).put("rating", "7." + n)
                .put("about", "Every autumn a village lets nine lanterns go over the lake. This year only eight come down, and Mara rows out to find the last one.");
        if (season == 0) o.put("like", like);
        if (n == 0) o.put("done", 34).put("left", "1 h 22 min left");
        if (n != 1) return o;
        int s = season == 0 ? 1 : season;
        for (int e = 1; e <= 6; e++) {
            JSONObject x = PhoneServer.obj("title", e == 6 ? "Episode 6" : "Part " + e, "line", s == 1 && e == 4 ? "18 min left" : e == 6 ? "On Jan 4, 2027" : 40 + e + " min", "art", PhoneNow.number(FILMS[(e + s) % 8][1])).put("episode", e);
            if (s == 1 && e == 4) x.put("done", 62);
            if (s == 1 && e < 4) x.put("seen", true);
            if (e == 6) x.put("later", true);
            eps.put(x);
        }
        return o.put("seasons", new JSONArray().put(1).put(2)).put("season", s).put("episodes", eps)
                .put("up", new JSONObject().put("season", 1).put("episode", 4).put("title", "Part 4").put("left", "18 min left").put("done", 62));
    }

    public JSONObject go(String phoneName, String id) {
        if (id.matches("[vl]:.+")) { // (4.69) a video, a channel
            synchronized (this) {
                opened.add(id);
            }
            asleep = false;
            play(3, 0);
            return PhoneServer.obj("said", "Playing on " + name, "name", FILMS[3][0]).put("ok", true);
        }
        String[] i = PhoneNow.item(id.startsWith("p:") ? "t:" + id.substring(2) : id);
        int n = i == null ? -1 : Integer.parseInt(i[1].substring(2));
        if (n < 0 || n >= FILMS.length) return null;
        synchronized (this) {
            opened.add(id);
        }
        asleep = false;
        play(n, n < 2 ? (n == 0 ? 2_530_000 : 4_610_000) : 0);
        return PhoneServer.obj("said", "Playing on " + name, "name", FILMS[n][0]).put("ok", true);
    }

    public boolean seek(String phoneName, long ms) {
        if (film < 0) return false;
        at = Math.max(0, Math.min(LENGTH, ms));
        since = System.currentTimeMillis();
        return true;
    }

    /** (4.72) A phone's screen: what came is kept in out/show. */
    private final StandInScreen screen = new StandInScreen(new File("out/show"));
    private volatile boolean hevc = true;
    private volatile int mostW = 3840, mostH = 2160;

    public int screens() { return old ? 0 : 1; }
    public JSONObject screen(String phone, byte[] pair, JSONObject asked) {
        return old ? null : screen.open(pair, asked, mostW, mostH, hevc); // (from before 4.72 it isn't there)
    }

    /** (4.73) Tele's own text box; {@code noBox}: a Tele from before it. */
    private volatile boolean noBox;

    public JSONObject field(long after, long waitMs) { return old || noBox ? null : StandInField.IT.look(after, waitMs); }
    public JSONObject type(String phoneName, int id, String text, int at, int to, boolean go) { return old || noBox ? null : StandInField.IT.put(id, text, at, to, go); }

    public String id() { return id; }
    public String name() { return name; }
    public int appVersion() { return 7; }
    public byte[] app() { return new byte[0]; }
    public String page(String hostPort) { return "<html>" + name + "</html>"; }
    public void code(String phoneName, String c, long until) { code = c; }
    public void codeEnded(String phoneName, boolean ok) { code = ""; }
    public void typing(String phoneName, boolean on) { typing = on; }
    public void remote(String phoneName, boolean on) { remote = on; }
    public Collection<PhoneServer.Phone> load() { return new ArrayList<>(); }
    public synchronized void save(Collection<PhoneServer.Phone> p) { phones = p; }
    public synchronized void log(String line) {
        log.add(line);
        System.out.println(name + ": " + line);
    }

    public JSONObject open(String phoneName, String text, String subject) {
        synchronized (this) {
            opened.add(text + (subject.isEmpty() ? "" : " | " + subject));
        }
        String t = (text + " " + subject).toLowerCase();
        if (t.contains("slow")) {
            try {
                Thread.sleep(3000);
            } catch (InterruptedException ignored) { }
        }
        if (t.contains("instagram.com") || t.contains("/page/private")) { // (one in this Mac's own pages too, to open for real)
            return PhoneServer.obj("said", "Instagram only shows that to people signed in there", "name", "", "what", "none").put("ok", false)
                    .put("show", text.replaceAll("(?s).*?(https?://\\S+).*", "$1"));
        }
        if (t.contains("x.com/")) return PhoneServer.obj("said", "Playing it on " + name, "name", "At dawn from the gateway to Mars", "what", "video");
        if (t.contains("nonsense")) return PhoneServer.obj("said", "Couldn't tell what that is", "name", "", "what", "none").put("ok", false);
        if (t.contains("youtu")) return PhoneServer.obj("said", "Playing on " + name, "name", "A video", "what", "youtube");
        if (t.contains("dune")) return PhoneServer.obj("said", "Showing it on " + name, "name", "Dune: Part Two", "what", "title");
        return PhoneServer.obj("said", "Searching on " + name, "name", "\u201C" + text + "\u201D", "what", "search");
    }

    public static void main(String[] a) throws Exception {
        StandIn tv = new StandIn(a[0]);
        PhoneServer link = new PhoneServer(tv);
        long[] offset = {0};
        link.clock = () -> System.currentTimeMillis() + offset[0];
        int port = link.start(Integer.parseInt(a[1]));
        if (System.getProperty("films") != null) films = new File(System.getProperty("films"));
        StandInRemote.onKey = tv::key;
        StandInRemote remote = new StandInRemote(a[0], Integer.parseInt(a[2]), Integer.parseInt(a[3]), a.length > 5 && "plain".equals(a[5]));
        HttpServer control = HttpServer.create(new InetSocketAddress(Integer.parseInt(a[4])), 0);
        control.createContext("/state", x -> {
            JSONObject o = new JSONObject();
            synchronized (tv) {
                o.put("id", tv.id).put("name", tv.name).put("port", port).put("code", tv.code).put("typing", tv.typing).put("remote", tv.remote)
                        .put("opened", new JSONArray(tv.opened)).put("log", new JSONArray(tv.log)).put("phones", tv.phones.size())
                        .put("film", tv.film).put("at", tv.film < 0 ? 0 : tv.at()).put("paused", tv.paused).put("arts", tv.arts).put("shelves", tv.shelves).put("screen", tv.screen.state());
            }
            remote.state(o);
            StandInField.IT.state(o);
            answer(x, o);
        });
        control.createContext("/do", x -> {
            Map<String, String> q = new HashMap<>();
            String raw = x.getRequestURI().getRawQuery();
            if (raw != null) for (String p : raw.split("&")) {
                int i = p.indexOf('=');
                if (i > 0) q.put(p.substring(0, i), java.net.URLDecoder.decode(p.substring(i + 1), "UTF-8"));
            }
            String what = q.getOrDefault("what", "");
            if ("forget".equals(what)) for (PhoneServer.Phone p : link.phones()) link.forget(p.id);
            else if ("clock".equals(what)) offset[0] = Long.parseLong(q.get("ms"));
            else if ("play".equals(what)) tv.play(Integer.parseInt(q.get("film")), Long.parseLong(q.getOrDefault("at", "0")));
            else if ("old".equals(what)) tv.old = "1".equals(q.get("on"));
            else if ("noremote".equals(what) || "remoteup".equals(what)) tv.samsung = "noremote".equals(what);
            else if ("seals".equals(what)) link.seals = "1".equals(q.get("on")); // (4.82) 0: a TV from before, which takes no encrypted requests
            else if ("game".equals(what)) tv.game = "1".equals(q.get("on"));
            else if ("hevc".equals(what)) tv.hevc = "1".equals(q.get("on"));
            else if ("most".equals(what)) {
                tv.mostW = Integer.parseInt(q.get("w"));
                tv.mostH = Integer.parseInt(q.get("h"));
            } else if ("close".equals(what)) tv.screen.say(com.ethan.link.ScreenWire.CLOSED, 0);
            else if ("slower".equals(what)) tv.screen.say(com.ethan.link.ScreenWire.SLOWER, Integer.parseInt(q.get("bits")));
            else if ("nobox".equals(what)) tv.noBox = "1".equals(q.get("on"));
            else if ("box".equals(what)) StandInField.IT.open(q.get("value"), q.getOrDefault("hint", "Search Tube"), true); // Tele's own box (no value: none any more)
            else if ("letters".equals(what)) StandInField.IT.insert(q.get("value")); // typed on the TV
            else if ("cursor".equals(what)) StandInField.IT.move(Integer.parseInt(q.get("at")));
            else if ("left".equals(what)) tv.left = Integer.parseInt(q.get("min"));
            else if ("clear".equals(what)) synchronized (tv) {
                tv.opened.clear();
                tv.log.clear();
            }
            remote.act(what, q);
            answer(x, new JSONObject().put("ok", true));
        });
        control.createContext("/page/", x -> { // a web page to share
            String title = x.getRequestURI().getPath().substring(6);
            byte[] b = ("<!doctype html><meta name=viewport content='width=device-width'><title>" + title + "</title><h1>" + title + "</h1><p>A page to share.")
                    .getBytes(StandardCharsets.UTF_8);
            x.getResponseHeaders().set("Content-Type", "text/html; charset=utf-8");
            x.sendResponseHeaders(200, b.length);
            x.getResponseBody().write(b);
            x.close();
        });
        control.setExecutor(null);
        control.start();
        System.out.println(a[0] + " (" + tv.id + "): link on " + port + ", remote on " + a[2] + " and " + a[3] + ", control on " + a[4]);
    }

    private static void answer(com.sun.net.httpserver.HttpExchange x, JSONObject o) throws java.io.IOException {
        byte[] b = o.toString().getBytes(StandardCharsets.UTF_8);
        x.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        x.sendResponseHeaders(200, b.length);
        x.getResponseBody().write(b);
        x.close();
    }
}
