package com.ethan.home;

import org.json.JSONObject;

/**
 * (4.66) What's on this TV, for the phone's remote (Tele on his iPhone and Android phones shows it on top): the player on
 * screen says it, the phone asks for it every few seconds while its remote is open ({@link PhoneServer}'s /now). Names,
 * times and a picture's own number, never a link. Plain Java.
 */
final class PhoneNow {
    static final String NONE = "none", FILM = "film", SHOW = "show", LIVE = "live", VIDEO = "video", TRAILER = "trailer";

    final String what;
    /** The name ("Dune: Part Two", the program on the channel, the video), and a line under it ("Season 2, episode 3"). */
    String title = "", line = "";
    /** Where it is and how long it is (ms; 0: not known, or live). */
    long at, length;
    boolean paused;
    /** The phone may move it to another place. */
    boolean seek;
    /** Its picture's address, for this TV only: the phone gets its number. {@code logo}: a channel's sign, not a picture. */
    String picture;
    boolean logo;

    PhoneNow(String what) {
        this.what = what;
    }

    static PhoneNow none() {
        return new PhoneNow(NONE);
    }

    /** The TV's screen is off: the phone's list of TVs shows it asleep. */
    static JSONObject asleep() {
        JSONObject o = none().json(null);
        PhoneServer.put(o, "asleep", true);
        return o;
    }

    PhoneNow named(String title, String line) {
        this.title = title == null ? "" : title.trim();
        this.line = line == null ? "" : line.trim();
        return this;
    }

    PhoneNow place(long at, long length, boolean paused, boolean seek) {
        this.length = Math.max(0, length);
        this.at = Math.max(0, this.length > 0 ? Math.min(at, this.length) : at);
        this.paused = paused;
        this.seek = seek && this.length > 0;
        return this;
    }

    PhoneNow pictured(String address, boolean logo) {
        picture = address == null || address.isEmpty() ? null : address;
        this.logo = logo && picture != null;
        return this;
    }

    /** For the phone; {@code art}: its picture's number (null: none). */
    JSONObject json(String art) {
        JSONObject o = PhoneServer.obj("what", what);
        if (NONE.equals(what)) return o;
        PhoneServer.put(o, "title", title);
        if (!line.isEmpty()) PhoneServer.put(o, "line", line);
        PhoneServer.put(o, "at", at);
        PhoneServer.put(o, "length", length);
        PhoneServer.put(o, "paused", paused);
        PhoneServer.put(o, "seek", seek);
        if (art != null) {
            PhoneServer.put(o, "art", art);
            if (logo) PhoneServer.put(o, "logo", true);
        }
        return o;
    }

    /** "Season 2, episode 3: The One With the Cat" (the name only when it's a name, not "Episode 3"). */
    static String episode(int season, int episode, String name) {
        if (season <= 0 || episode <= 0) return "";
        String n = name == null ? "" : name.trim();
        if (n.matches("(?i)(episode|ep\\.?|folge|chapter)\\s*\\d+")) n = "";
        return "Season " + season + ", episode " + episode + (n.isEmpty() ? "" : ": " + n);
    }

    /** "1 h 22 min left" ("Under a minute left"). */
    static String left(long ms) {
        long m = Math.round(ms / 60_000.0);
        if (m < 1) return "under a minute left";
        return (m >= 60 ? m / 60 + " h" + (m % 60 > 0 ? " " + m % 60 + " min" : "") : m + " min") + " left";
    }

    private static final java.util.regex.Pattern HOURS = java.util.regex.Pattern.compile("(\\d+)\\s*h", java.util.regex.Pattern.CASE_INSENSITIVE),
            MINUTES = java.util.regex.Pattern.compile("(\\d+)\\s*m", java.util.regex.Pattern.CASE_INSENSITIVE);

    /** A length in words ("2 h 35 min", "155 min", "48m") in ms; 0: none in it. */
    static long length(String words) {
        if (words == null) return 0;
        long m = 0;
        java.util.regex.Matcher h = HOURS.matcher(words), n = MINUTES.matcher(words);
        if (h.find()) m += 60L * Integer.parseInt(h.group(1));
        if (n.find()) m += Integer.parseInt(n.group(1));
        if (m == 0 && words.trim().matches("\\d{1,3}")) m = Integer.parseInt(words.trim());
        return m * 60_000L;
    }

    private static final java.util.regex.Pattern ITEM = java.util.regex.Pattern.compile(
            "(cw|t):([A-Za-z0-9_-]{3,24})(?::(movie|series))?(?::([0-9]{1,4}):([0-9]{1,5}))?");

    /**
     * An item of the phone's shelf from its id ("cw:tt0903747:series:2:3", "t:tt1160419:movie"): {kind, title's id, type or
     * null, season or null, episode or null}; null: not one ({@link PhoneShelf} makes them).
     */
    static String[] item(String id) {
        java.util.regex.Matcher m = ITEM.matcher(id == null ? "" : id);
        return m.matches() ? new String[]{m.group(1), m.group(2), m.group(3), m.group(4), m.group(5)} : null;
    }

    /** A picture's number for the phone, from its address: the same address, the same number (FNV-1a, 64 bits). */
    static String number(String address) {
        long h = 0xcbf29ce484222325L;
        for (int i = 0; i < address.length(); i++) {
            h ^= address.charAt(i);
            h *= 0x100000001b3L;
        }
        return String.format(java.util.Locale.US, "%016x", h);
    }
}
