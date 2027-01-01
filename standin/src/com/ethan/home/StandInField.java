package com.ethan.home;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * The stand-in's text field with the focus, as both ends of a phone reach it: Tele's own box ({@link #own}), which its phone link reads and
 * writes whole (TypeBox on the TVs), and any field at all, which the TV's remote service types into.
 */
public final class StandInField {
    public static final StandInField IT = new StandInField();

    /** Told after each change: {@code fresh}: another field (or none). */
    public volatile java.util.function.Consumer<Boolean> heard;
    private StringBuilder text;
    private String hint = "";
    private boolean own;
    private int at, to, id, puts;
    private long n = 1;
    private final List<String> went = new ArrayList<>();

    /** A field with the focus on the TV ({@code own}: Tele's); null: none. */
    public void open(String value, String hint, boolean own) {
        synchronized (this) {
            text = value == null ? null : new StringBuilder(value);
            this.hint = hint == null ? "" : hint;
            this.own = own && value != null;
            at = to = value == null ? 0 : value.length();
            id++;
            change();
        }
        say(true);
    }

    private synchronized void change() {
        n++;
        notifyAll();
    }

    private void say(boolean fresh) {
        java.util.function.Consumer<Boolean> h = heard;
        if (h != null) h.accept(fresh);
    }

    /** Typed at the cursor: on the TV, or by the remote service. */
    public void insert(String t) {
        synchronized (this) {
            if (text == null) text = new StringBuilder();
            text.replace(at, to, t);
            at = to = at + t.length();
            change();
        }
        say(false);
    }

    /** Delete: one letter (an emoji whole). */
    public boolean delete() {
        synchronized (this) {
            if (text == null || at == 0 && to == 0) return false;
            int from = to > at ? at : at - Character.charCount(text.codePointBefore(at));
            text.delete(from, to);
            at = to = from;
            change();
        }
        say(false);
        return true;
    }

    public void move(int where) {
        synchronized (this) {
            if (text == null) return;
            at = to = Math.max(0, Math.min(where, text.length()));
            change();
        }
    }

    public synchronized String text() {
        return text == null ? "" : text.toString();
    }

    public synchronized boolean there() {
        return text != null;
    }

    public synchronized int at() {
        return at;
    }

    public synchronized String hint() {
        return hint;
    }

    /** Nothing in it, as a new test starts. */
    public synchronized void clear() {
        text = null;
        own = false;
        at = to = puts = 0;
        went.clear();
        change();
    }

    /** As TypeBox answers a phone. */
    synchronized JSONObject look(long after, long waitMs) {
        long till = System.currentTimeMillis() + waitMs;
        for (long left; n == after && (left = till - System.currentTimeMillis()) > 0; ) {
            try {
                wait(left);
            } catch (InterruptedException e) {
                break;
            }
        }
        JSONObject o = new JSONObject().put("n", n).put("open", own);
        if (own) o.put("id", id).put("text", text.toString()).put("at", at).put("to", to).put("hint", hint);
        return o;
    }

    JSONObject put(int which, String t, int a, int b, boolean go) {
        boolean changed = false;
        synchronized (this) {
            if (own && which == id) {
                puts++;
                changed = !t.contentEquals(text);
                if (changed) {
                    text = new StringBuilder(t);
                    n++;
                }
                at = Math.max(0, Math.min(a, t.length()));
                to = Math.max(at, Math.min(b, t.length()));
                if (go) went.add(t);
                notifyAll();
            }
        }
        if (changed) say(false);
        return look(0, 0);
    }

    synchronized void state(JSONObject o) {
        o.put("box", own ? text.toString() : JSONObject.NULL).put("boxAt", at).put("boxPuts", puts).put("boxWent", new org.json.JSONArray(went));
    }
}
