# HebFix __VERSION__
# HebFix - תיקון אוטומטי של עברית שהוקלדה במקלדת אנגלית (ולהפך)
# הכל רץ מקומית: בדיקת האיות של Windows, ללא רשת, ללא כתיבת הקלדות לדיסק.
#
# הפעלה:
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File HebFix.ps1
#
# קיצור מקשים: Ctrl+Shift+Space
#   - באמצע מילה: ממיר את המילה הנוכחית
#   - מיד אחרי תיקון אוטומטי: מבטל אותו (והמילה נכנסת לרשימת ההתעלמות)
#   - מיד אחרי מילה שלא תוקנה: ממיר אותה
#   - אחרת: ממיר את הטקסט המסומן

# ---------- הגדרות ----------
$MinLetters = 2          # מינימום אותיות במילה לתיקון אוטומטי
$ReverseToo = $true      # לתקן גם אנגלית שהוקלדה במקלדת עברית
$ExcludedProcesses = @('KeePass', 'KeePassXC', '1Password', 'Bitwarden', 'mstsc', 'vmconnect')
# -----------------------------

$code = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace HebFixNS {

[ComImport, Guid("8E018A9D-2415-4677-BF08-794EA61F94BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISpellCheckerFactory {
    [PreserveSig] int get_SupportedLanguages(out IntPtr v);
    [PreserveSig] int IsSupported([MarshalAs(UnmanagedType.LPWStr)] string tag, out int ok);
    [PreserveSig] int CreateSpellChecker([MarshalAs(UnmanagedType.LPWStr)] string tag, out ISpellChecker c);
}
[ComImport, Guid("B6FD0B71-E2BC-4653-8D05-F197E412770B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISpellChecker {
    [PreserveSig] int get_LanguageTag(out IntPtr v);
    [PreserveSig] int Check([MarshalAs(UnmanagedType.LPWStr)] string text, out IEnumSpellingError e);
}
[ComImport, Guid("803E3BD4-2828-4410-8290-418D1D73C762"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IEnumSpellingError { [PreserveSig] int Next(out IntPtr err); }
[ComImport, Guid("7AB36653-1796-484B-BDFA-E74F1DB7C1DC")] class SpellCheckerFactory {}

public static class Spell {
    static ISpellChecker he, en;
    public static bool Init() {
        // יצירה בתהליכון MTA, כדי שאפשר יהיה לבדוק איות גם מתוך ה-hook
        return Task.Run(() => InitCore()).Result;
    }
    static bool InitCore() {
        try {
            var f = (ISpellCheckerFactory)new SpellCheckerFactory();
            int okH, okE;
            f.IsSupported("he-IL", out okH); f.IsSupported("en-US", out okE);
            if (okH == 0 || okE == 0) return false;
            if (f.CreateSpellChecker("he-IL", out he) != 0) return false;
            if (f.CreateSpellChecker("en-US", out en) != 0) return false;
            return true;
        } catch { return false; }
    }
    static bool Ok(ISpellChecker c, string w) {
        IEnumSpellingError e;
        int hr = c.Check(w, out e);
        if (hr != 0 || e == null) return false;
        IntPtr p;
        int r = e.Next(out p);
        if (p != IntPtr.Zero) Marshal.Release(p);
        Marshal.ReleaseComObject(e);
        return r == 1; // S_FALSE = no spelling errors
    }
    public static bool HeOk(string w) { return Ok(he, w); }
    public static bool EnOk(string w) { return Ok(en, w); }
}

public static class App {
    // ---------- Win32 ----------
    delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, HookProc fn, IntPtr hMod, uint tid);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int n, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll")] static extern short GetKeyState(int vk);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint tid);
    [DllImport("user32.dll")] static extern int GetKeyboardLayoutList(int n, IntPtr[] list);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint tid, ref GUITHREADINFO info);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);

    [StructLayout(LayoutKind.Sequential)] struct KBDLLHOOKSTRUCT { public uint vk, scan, flags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx, dy; public uint data, flags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Explicit)] struct INPUTU { [FieldOffset(0)] public KEYBDINPUT ki; [FieldOffset(0)] public MOUSEINPUT mi; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public INPUTU u; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int l, t, r, b; }
    [StructLayout(LayoutKind.Sequential)] struct GUITHREADINFO {
        public int cbSize, flags; public IntPtr active, focus, capture, menuOwner, moveSize, caret; public RECT rc;
    }

    // ---------- מיפוי מקשים ----------
    const string EngKeys = "abcdefghijklmnopqrstuvwxyz;,.'/";
    const string HebKeys = "שנבגקכעיןחלךצמםפ/רדאוה'סטזףתץ,.";

    static char VkToEng(int vk) {
        if (vk >= 0x41 && vk <= 0x5A) return (char)('a' + vk - 0x41);
        switch (vk) { case 0xBA: return ';'; case 0xBC: return ','; case 0xBE: return '.'; case 0xDE: return '\''; case 0xBF: return '/'; }
        return '\0';
    }
    static int CharToVk(char c) {
        if (c >= 'a' && c <= 'z') return 0x41 + (c - 'a');
        switch (c) { case ';': return 0xBA; case ',': return 0xBC; case '.': return 0xBE; case '\'': return 0xDE; case '/': return 0xBF; }
        return -1;
    }
    static char EngToHeb(char c) { int i = EngKeys.IndexOf(c); return i < 0 ? c : HebKeys[i]; }
    static char HebToEng(char c) { int i = HebKeys.IndexOf(c); return i < 0 ? c : EngKeys[i]; }

    static bool IsWordKey(int vk) { return (vk >= 0x41 && vk <= 0x5A && vk != 0x51) || vk == 0xBA || vk == 0xBC || vk == 0xBE; }
    static bool IsPrintable(int vk) {
        return (vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A) || (vk >= 0x60 && vk <= 0x6F)
            || (vk >= 0xBA && vk <= 0xC0) || (vk >= 0xDB && vk <= 0xDF) || vk == 0xE2;
    }
    static bool IsTerminator(int vk, bool shift) {
        return vk == 0x20 || vk == 0x0D || vk == 0x09 || vk == 0xDE || vk == 0xBF || (vk == 0x31 && shift);
    }
    // התו שמקש הסיום מייצר בכל פריסה (null = Enter/Tab)
    static string TermChar(int vk, bool shift, bool heb) {
        switch (vk) {
            case 0x20: return " ";
            case 0xDE: return shift ? "\"" : (heb ? "," : "'");
            case 0xBF: return shift ? "?" : (heb ? "." : "/");
            case 0x31: return "!";
        }
        return null;
    }

    // דגלים שנשמרים בבאפר יחד עם קוד המקש: Shift היה לחוץ, Caps Lock היה דולק
    const int SH = 0x100, CP = 0x200, VKM = 0xFF;

    static string KeysToEng(int[] keys) { var sb = new StringBuilder(); foreach (int k in keys) sb.Append(VkToEng(k & VKM)); return sb.ToString(); }
    static string KeysToHeb(int[] keys) { var sb = new StringBuilder(); foreach (int k in keys) sb.Append(EngToHeb(VkToEng(k & VKM))); return sb.ToString(); }
    static int LetterCount(int[] keys) { return keys.Length; } // כל מקשי המילה הם אותיות בעברית

    // מילים באנגלית בנות 2 אותיות (בודק האיות מקבל גם קיצורים כמו kt/fi/ha)
    static readonly HashSet<string> En2 = new HashSet<string>(("am an as at be by do go he hi if in is it me my no of oh ok on or so to up us we ah eh ex hm ok ox pa ma yo ya ye tv pc pm id ad").Split(' '));

    // ראשי תיבות נפוצים שנכתבים באותיות גדולות בכוונה. בודק האיות לא עוזר כאן:
    // הוא מאשר כל מילה באותיות גדולות, ולא מכיר את API או SQL באותיות קטנות
    static readonly HashSet<string> Acronyms = new HashSet<string>((
        "ai hr it pr qa ui ux cv dj vp hd uk eu un gb mb kb ml cm mm km kg ip bc ce ny la dc pc tv id ok os us " +
        "api sql css php json xml html http https url dns vpn lan wan usb pdf cpu gpu ram ssd hdd sms gps ios " +
        "gpt crm erp ceo cto cfo coo cio ciso kpi roi seo faq diy fyi asap nasa fbi cia ibm bmw nba nfl usa idf " +
        "sap aws gcp sdk ide npm git ssh ftp tcp udp ssl tls mfa sso iso gdpr hmo ups dhl").Split(' '));
    static bool IsLetters(string w) { foreach (char c in w) if (c < 'a' || c > 'z') return false; return w.Length > 0; }

    static bool EnValid(string eng) {
        string w = eng.TrimEnd(';', ',', '.');
        if (w.Length == 0) return false;
        foreach (char c in w) if (c < 'a' || c > 'z') return false;
        if (w.Length == 1) return w == "a" || w == "i";
        if (w.Length == 2) return En2.Contains(w);
        return Spell.EnOk(w);
    }

    // 0 = ללא שינוי, 1 = להפוך לעברית, 2 = להפוך לאנגלית
    static int Decide(string eng, string heb, bool engLayout, int letters) {
        if (ignore.Contains(eng)) return 0;
        if (engLayout) {
            if (letters >= minLetters && !EnValid(eng) && Spell.HeOk(heb)) return 1;
        } else if (reverse) {
            if (letters >= Math.Max(minLetters, 3) && !Spell.HeOk(heb) && EnValid(eng)) return 2;
        }
        return 0;
    }

    // מילה רגילה (בלי Caps Lock): תיקון פריסה, ואם לא היה כזה, תיקון כתיב. מחזיר את התיקון או null
    static string DecidePlain(string eng, string heb, bool engLayout, int letters, out bool spelled) {
        spelled = false;
        int t = Decide(eng, heb, engLayout, letters);
        if (t != 0) return t == 1 ? heb : eng;
        if (engLayout || !spellOn || ignore.Contains(eng)) return null;
        string s = SpellFix(heb);
        spelled = s != null;
        return s;
    }

    // ---------- תיקון כתיב: אותיות שנשמעות אותו דבר ----------
    // מילה שבודק האיות דוחה: מחליפים אות אחת בתוך קבוצה, ומתקנים רק אם יוצאת בדיוק מילה תקינה אחת
    static bool spellOn = true;
    static readonly string[] SoundGroups = { "כקח", "תט", "אע", "סש" };
    static string SpellFix(string w) {
        if (w.Length < 3 || ignore.Contains(w)) return null;
        foreach (char c in w) if (c < 'א' || c > 'ת') return null;
        for (int i = 2; i < w.Length; i++) if (w[i] == w[i - 1] && w[i] == w[i - 2]) return null; // חחח, ההה
        if (Spell.HeOk(w)) return null;
        string found = null;
        for (int i = 0; i < w.Length; i++) {
            bool end = i == w.Length - 1;
            char c = w[i] == 'ך' ? 'כ' : w[i];
            foreach (string g in SoundGroups) {
                if (g.IndexOf(c) < 0) continue;
                foreach (char b0 in g) {
                    if (b0 == c) continue;
                    char b = end && b0 == 'כ' ? 'ך' : b0; // בסוף מילה: אות סופית
                    string n = w.Substring(0, i) + b + w.Substring(i + 1);
                    if (n == found || !Spell.HeOk(n)) continue;
                    if (found != null) return null; // יותר מאפשרות אחת: לא נוגעים
                    found = n;
                }
            }
        }
        return found;
    }

    // ---------- Caps Lock ----------
    // 0 = מילה רגילה, 1 = הכל עם Caps ובלי Shift (שלום יצא AKUO), 2 = הדפוס hELLO,
    // 4 = Caps Lock נלחץ באמצע המילה, בלי Shift (עכשיו יצא עכAHU), 3 = אחר: לא מתקנים
    static int CapsKind(int[] keys) {
        bool anyFlag = false, allCaps = true, anyShift = false;
        foreach (int k in keys) {
            if ((k & (SH | CP)) != 0) anyFlag = true;
            if ((k & CP) == 0) allCaps = false;
            if ((k & SH) != 0) anyShift = true;
        }
        if (!anyFlag) return 0;
        if (!anyShift) return allCaps ? 1 : 4;
        if (!allCaps) return 3;
        if (keys.Length < 2 || (keys[0] & SH) == 0) return 3;
        for (int i = 1; i < keys.Length; i++) if ((keys[i] & SH) != 0) return 3;
        foreach (int k in keys) { int v = k & VKM; if (v < 0x41 || v > 0x5A) return 3; }
        return 2;
    }
    // המילה כפי שהיא מופיעה על המסך. בפריסה עברית, Caps בלי Shift (או Shift בלי Caps) מקליד אנגלית
    static string ScreenOf(int[] keys, bool hebLayout) {
        var sb = new StringBuilder();
        foreach (int k in keys) {
            bool cp = (k & CP) != 0, sh = (k & SH) != 0;
            char c = VkToEng(k & VKM);
            if (hebLayout && cp == sh) sb.Append(EngToHeb(c));
            else sb.Append(cp != sh ? char.ToUpperInvariant(c) : c);
        }
        return sb.ToString();
    }
    // ראשי תיבות בתוך מילה מעורבת, כמו הAPI או בSQL: רצף אותיות שהוקלד עם Caps ונמצא ברשימה
    static bool HasAcronym(int[] keys) {
        var sb = new StringBuilder();
        for (int i = 0; i <= keys.Length; i++) {
            if (i < keys.Length && (keys[i] & CP) != 0) { sb.Append(VkToEng(keys[i] & VKM)); continue; }
            if (sb.Length > 0 && Acronyms.Contains(sb.ToString())) return true;
            sb.Clear();
        }
        return false;
    }
    // התיקון למילה שהוקלדה עם Caps Lock, או null אם לא מתקנים
    static string DecideCaps(int kind, int[] keys, bool engLayout, string screen) {
        if (ignore.Contains(screen)) return null;
        string eng = KeysToEng(keys), heb = KeysToHeb(keys);
        int letters = LetterCount(keys);
        if (kind == 1) {
            // ראשי תיבות באנגלית (NASA, HTML, AI) נשארים. בודק האיות מאשר כל מילה באותיות גדולות,
            // ולכן בודקים גם את הצורה Nasa (רק מ-3 אותיות: בצורה הזו הוא מקבל כמעט כל צמד אותיות), וגם רשימה קבועה
            if (letters < minLetters || EnValid(eng) || Acronyms.Contains(eng)) return null;
            if (eng.Length > 2 && IsLetters(eng) && Spell.EnOk(char.ToUpperInvariant(eng[0]) + eng.Substring(1))) return null;
            if (Spell.HeOk(heb)) return heb;
        } else if (kind == 2 && engLayout) {
            return char.ToUpperInvariant(eng[0]) + eng.Substring(1);
        } else if (kind == 4) {
            if (letters < minLetters || HasAcronym(keys)) return null;
            if (engLayout) {
                if (EnValid(eng)) return eng;            // helLO -> hello
                if (Spell.HeOk(heb)) return heb;         // akUO -> שלום
            } else {
                if (Spell.HeOk(heb)) return heb;         // עכAHU -> עכשיו
                if (reverse && EnValid(eng)) return eng;
            }
        }
        return null;
    }

    // ---------- מצב ----------
    static IntPtr kbHook, msHook; static HookProc kbProc, msProc;
    static IntPtr hklHe, hklEn;
    static NotifyIcon tray; static ToolStripMenuItem pauseItem;
    static bool paused;
    static List<int> buf = new List<int>();
    static IntPtr wordWnd;
    // orig = מה שהוקלד, conv = הגרסה המומרת. שניהם כולל תו הסיום
    class Last { public string orig, conv, key; public bool origHeb, convHeb, auto, caps; }
    static Last last;
    static HashSet<string> ignore = new HashSet<string>();
    static string ignorePath;
    static int minLetters = 2; static bool reverse = true;
    static HashSet<string> excluded = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    static Dictionary<uint, string> pidNames = new Dictionary<uint, string>();

    static bool Dn(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

    static uint FgThread(IntPtr fg) { uint pid; return GetWindowThreadProcessId(fg, out pid); }
    static IntPtr FocusWnd(IntPtr fg) {
        var gi = new GUITHREADINFO(); gi.cbSize = Marshal.SizeOf(typeof(GUITHREADINFO));
        return GetGUIThreadInfo(FgThread(fg), ref gi) ? gi.focus : IntPtr.Zero;
    }
    static int LangOf(IntPtr fg) { return (int)((long)GetKeyboardLayout(FgThread(fg)) & 0x3FF); }

    static bool IsBlocked(IntPtr fg) {
        uint pid; GetWindowThreadProcessId(fg, out pid);
        string name;
        if (!pidNames.TryGetValue(pid, out name)) {
            try { name = Process.GetProcessById((int)pid).ProcessName; } catch { name = ""; }
            pidNames[pid] = name;
        }
        if (excluded.Contains(name)) return true;
        IntPtr f = FocusWnd(fg);
        if (f != IntPtr.Zero) {
            var sb = new StringBuilder(64); GetClassName(f, sb, 64);
            if (sb.ToString().IndexOf("Edit", StringComparison.OrdinalIgnoreCase) >= 0 && (GetWindowLong(f, -16) & 0x20) != 0) return true;
        }
        return false;
    }

    static void ResetAll() { buf.Clear(); last = null; wordWnd = IntPtr.Zero; }

    // ---------- שליחת הקלדות ----------
    static INPUT Key(ushort vk, ushort scan, uint flags) {
        var i = new INPUT(); i.type = 1; i.u.ki.wVk = vk; i.u.ki.wScan = scan; i.u.ki.dwFlags = flags; return i;
    }
    static void Replace(int backspaces, string text, int termVk, bool toggleCaps = false) {
        var list = new List<INPUT>();
        for (int i = 0; i < backspaces; i++) { list.Add(Key(0x08, 0, 0)); list.Add(Key(0x08, 0, 2)); }
        foreach (char c in text) {
            if (c == '\r') continue;
            if (c == '\n') { list.Add(Key(0x0D, 0, 0)); list.Add(Key(0x0D, 0, 2)); continue; }
            list.Add(Key(0, c, 4)); list.Add(Key(0, c, 4 | 2));
        }
        if (termVk > 0) { list.Add(Key((ushort)termVk, 0, 0)); list.Add(Key((ushort)termVk, 0, 2)); }
        if (toggleCaps) { list.Add(Key(0x14, 0x3A, 0)); list.Add(Key(0x14, 0x3A, 2)); }
        if (list.Count > 0) SendInput((uint)list.Count, list.ToArray(), Marshal.SizeOf(typeof(INPUT)));
    }
    static void SwitchLayout(bool toHeb) {
        IntPtr hkl = toHeb ? hklHe : hklEn;
        if (hkl == IntPtr.Zero) return;
        IntPtr fg = GetForegroundWindow();
        IntPtr f = FocusWnd(fg);
        PostMessage(fg, 0x50, IntPtr.Zero, hkl);   // WM_INPUTLANGCHANGEREQUEST
        if (f != IntPtr.Zero && f != fg) PostMessage(f, 0x50, IntPtr.Zero, hkl);
    }

    // ---------- Hooks ----------
    static IntPtr KbCallback(int nCode, IntPtr wParam, IntPtr lParam) {
        if (nCode >= 0) {
            int msg = wParam.ToInt32();
            if (msg == 0x100 || msg == 0x104) {
                var k = (KBDLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(KBDLLHOOKSTRUCT));
                if ((k.flags & 0x10) == 0) { // לא הקלדה מלאכותית
                    try { if (OnKeyDown((int)k.vk)) return (IntPtr)1; } catch { ResetAll(); }
                }
            }
        }
        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }
    static IntPtr MsCallback(int nCode, IntPtr wParam, IntPtr lParam) {
        if (nCode >= 0) {
            int m = wParam.ToInt32();
            if (m == 0x201 || m == 0x204 || m == 0x207) ResetAll();
        }
        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    static bool OnKeyDown(int vk) {
        bool shift = Dn(0x10), ctrl = Dn(0x11), alt = Dn(0x12), win = Dn(0x5B) || Dn(0x5C);
        if (vk == 0x20 && ctrl && shift && !alt && !win) {
            if (paused) return false;
            HotkeyAsync();
            return true;
        }
        if (paused) return false;
        if (vk == 0x10 || vk == 0xA0 || vk == 0xA1 || vk == 0x11 || vk == 0xA2 || vk == 0xA3) return false;
        if (vk == 0x14) { last = null; return false; } // Caps Lock באמצע מילה: המילה נמשכת, כל מקש זוכר את מצב ה-Caps שלו
        if (vk == 0x12 || vk == 0xA4 || vk == 0xA5 || vk == 0x5B || vk == 0x5C) { ResetAll(); return false; }
        if (ctrl || alt || win) { ResetAll(); return false; }
        if (vk >= 0xA6 && vk <= 0xB7) return false; // מקשי מדיה

        IntPtr fg = GetForegroundWindow();
        if (fg != wordWnd) { buf.Clear(); last = null; wordWnd = fg; }
        last = null;

        if (vk == 0x08) { if (buf.Count > 0) buf.RemoveAt(buf.Count - 1); return false; }
        if (IsTerminator(vk, shift)) return OnTerminator(vk, shift, fg);
        if (IsWordKey(vk)) {
            bool caps = (GetKeyState(0x14) & 1) != 0;
            buf.Add(vk | (shift ? SH : 0) | (caps ? CP : 0));
            return false;
        }
        if (IsPrintable(vk)) { buf.Add(-1); return false; }
        buf.Clear();
        return false;
    }

    static bool OnTerminator(int vk, bool shift, IntPtr fg) {
        int[] keys = buf.ToArray(); buf.Clear();
        if (keys.Length == 0 || Array.IndexOf(keys, -1) >= 0) return false;
        int kind = CapsKind(keys);
        if (kind == 3) return false;
        int lang = LangOf(fg);
        bool isEng = lang == 0x09, isHeb = lang == 0x0D;
        if (!isEng && !isHeb) return false;
        if (kind == 2 && !isEng) return false;

        string eng = KeysToEng(keys), heb = KeysToHeb(keys);
        string tE = TermChar(vk, shift, false), tH = TermChar(vk, shift, true);
        int letters = LetterCount(keys);

        var l = new Last(); l.origHeb = isHeb;
        Func<string> decide;   // מחזיר את המילה המתוקנת, או null
        string manual;         // ההמרה ל-Ctrl+Shift+Space אם לא תוקן אוטומטית
        bool spelled = false;  // תיקון כתיב (המילה נשארת בעברית)
        if (kind == 0) {
            l.orig = isEng ? eng + tE : heb + tH;
            l.key = eng;
            manual = isEng ? heb : eng;
            decide = () => DecidePlain(eng, heb, isEng, letters, out spelled);
        } else {
            // Caps Lock: על המסך יש אותיות אנגליות גדולות, ואם Caps עדיין דולק גם תו סיום של אנגלית, גם בפריסה עברית
            string screen = ScreenOf(keys, isHeb);
            l.caps = (keys[keys.Length - 1] & CP) != 0; // Caps Lock עדיין דולק: לכבות אחרי התיקון
            l.orig = screen + (l.caps || isEng ? tE : tH);
            l.key = screen;
            manual = kind == 2 ? char.ToUpperInvariant(eng[0]) + eng.Substring(1) : heb;
            decide = () => DecideCaps(kind, keys, isEng, screen);
        }

        string fix = null;
        if (!IsBlocked(fg)) {
            var task = Task.Run(decide); // בדיקת איות מחוץ ל-hook
            if (task.Wait(400)) fix = task.Result;
        }
        l.auto = fix != null;
        spelled = spelled && l.auto; // אם הבדיקה לא הסתיימה בזמן, אין תיקון
        if (spelled) l.key = heb;    // ביטול נכנס לרשימת ההתעלמות כמילה העברית שהוקלדה
        string conv = fix ?? manual;
        l.convHeb = spelled || conv == heb;
        l.conv = conv + (l.convHeb ? tH : tE);
        if (tE != null) last = l;
        if (!l.auto) return false;

        SwitchLayout(l.convHeb);
        Replace(keys.Length, l.conv, tE == null ? vk : 0, l.caps);
        string msg = (spelled ? "תיקון כתיב: " : "תוקן ל: ") + fix;
        if (l.convHeb != l.origHeb) msg += "\n" + (l.convHeb ? "המקלדת הוחלפה לעברית" : "המקלדת הוחלפה לאנגלית");
        if (l.caps) msg += "\n" + "Caps Lock כובה";
        Notify(msg);
        return true; // מקש הסיום נבלע ונשלח מחדש אחרי התיקון
    }

    // ---------- קיצור מקשים ----------
    static async void HotkeyAsync() {
        try {
            for (int i = 0; i < 150 && (Dn(0x10) || Dn(0x11) || Dn(0x12)); i++) await Task.Delay(20);
            IntPtr fg = GetForegroundWindow();
            if (fg != wordWnd) { buf.Clear(); last = null; }

            if (buf.Count > 0) {
                int[] keys = buf.ToArray(); buf.Clear();
                if (Array.IndexOf(keys, -1) >= 0) return;
                int kind = CapsKind(keys);
                if (kind == 1 || kind == 4) { // AKUO או עכAHU באמצע מילה: לעברית ולכבות את Caps Lock
                    SwitchLayout(true);
                    Replace(keys.Length, KeysToHeb(keys), 0, (keys[keys.Length - 1] & CP) != 0);
                    return;
                }
                if (kind != 0) return;
                bool toHeb = LangOf(fg) != 0x0D;
                SwitchLayout(toHeb);
                Replace(keys.Length, toHeb ? KeysToHeb(keys) : KeysToEng(keys), 0);
                return;
            }
            if (last != null) {
                Last l = last; last = null;
                if (l.auto) {
                    // ביטול תיקון אוטומטי. אם התיקון כיבה את Caps Lock, מדליקים אותו שוב
                    SwitchLayout(l.origHeb);
                    Replace(l.conv.Length, l.orig, 0, l.caps);
                    AddIgnore(l.key);
                } else {
                    SwitchLayout(l.convHeb);
                    Replace(l.orig.Length, l.conv, 0, l.caps);
                }
                return;
            }
            await ConvertSelection();
        } catch { }
    }

    static async Task ConvertSelection() {
        string saved = null;
        try { if (Clipboard.ContainsText()) saved = Clipboard.GetText(); } catch { }
        uint seq = GetClipboardSequenceNumber();
        var ins = new INPUT[] { Key(0x11, 0, 0), Key(0x43, 0, 0), Key(0x43, 0, 2), Key(0x11, 0, 2) };
        SendInput(4, ins, Marshal.SizeOf(typeof(INPUT)));
        string sel = null;
        for (int i = 0; i < 25; i++) {
            await Task.Delay(20);
            if (GetClipboardSequenceNumber() != seq) {
                await Task.Delay(30);
                try { sel = Clipboard.GetText(); } catch { }
                break;
            }
        }
        if (string.IsNullOrEmpty(sel)) return;
        int lat = 0, hebc = 0;
        foreach (char c in sel) { if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) lat++; else if (c >= 'א' && c <= 'ת') hebc++; }
        bool toHeb = lat >= hebc;
        var sb = new StringBuilder();
        foreach (char c in sel) sb.Append(toHeb ? EngToHeb(c) : HebToEng(c));
        SwitchLayout(toHeb);
        Replace(0, sb.ToString(), 0);
        await Task.Delay(150);
        if (saved != null) { try { Clipboard.SetText(saved); } catch { } }
    }

    static void AddIgnore(string w) {
        if (ignore.Add(w) && ignorePath != null) { try { File.AppendAllText(ignorePath, w + Environment.NewLine); } catch { } }
    }

    // ---------- הודעה קטנה אחרי כל תיקון אוטומטי (פעילה כברירת מחדל) ----------
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref Point p);
    static bool notifyOn = true;
    static string settingsPath;
    static Control ui;
    static ToastForm toast;
    static ToolStripMenuItem notifyItem;

    class ToastForm : Form {
        readonly Label text;
        readonly System.Windows.Forms.Timer timer;
        public ToastForm() {
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
            BackColor = Color.FromArgb(0, 102, 204);
            text = new Label { Dock = DockStyle.Fill, ForeColor = Color.White, Font = new Font("Segoe UI", 9.5f),
                               TextAlign = ContentAlignment.MiddleCenter, RightToLeft = RightToLeft.Yes };
            Controls.Add(text);
            timer = new System.Windows.Forms.Timer { Interval = 2500 };
            timer.Tick += delegate { timer.Stop(); Hide(); };
            text.Click += delegate { timer.Stop(); Hide(); };
        }
        // לא לוקח פוקוס מהחלון שבו מקלידים, תמיד מעל, לא בשורת המשימות
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams {
            get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80 | 0x8; return p; } // NOACTIVATE | TOOLWINDOW | TOPMOST
        }
        public void Pop(string msg, Point caret, bool hasCaret, Rectangle area) {
            text.Text = msg + "\n" + "Ctrl+Shift+Space לביטול";
            Size sz = TextRenderer.MeasureText(text.Text, text.Font);
            Size = new Size(sz.Width + 24, sz.Height + 14);
            int x, y;
            if (hasCaret) {
                x = caret.X - Width / 2; y = caret.Y + 8;
                if (y + Height > area.Bottom) y = caret.Y - Height - 32;
            } else {
                x = area.Right - Width - 16; y = area.Bottom - Height - 16;
            }
            x = Math.Max(area.Left, Math.Min(x, area.Right - Width));
            y = Math.Max(area.Top, Math.Min(y, area.Bottom - Height));
            Location = new Point(x, y);
            if (!Visible) Show();
            timer.Stop(); timer.Start();
        }
    }

    static void Notify(string msg) {
        if (!notifyOn || ui == null) return;
        // מיקום הסמן בחלון שבו מקלידים. תוכנות שלא מדווחות עליו (חלק מהדפדפנים): פינת המסך
        IntPtr fg = GetForegroundWindow();
        var gi = new GUITHREADINFO(); gi.cbSize = Marshal.SizeOf(typeof(GUITHREADINFO));
        var pt = new Point();
        bool hasCaret = GetGUIThreadInfo(FgThread(fg), ref gi) && gi.caret != IntPtr.Zero;
        if (hasCaret) { pt = new Point(gi.rc.l, gi.rc.b); hasCaret = ClientToScreen(gi.caret, ref pt); }
        Rectangle area = hasCaret ? Screen.FromPoint(pt).WorkingArea : Screen.FromHandle(fg).WorkingArea;
        ui.BeginInvoke(new Action(() => {
            try {
                if (toast == null || toast.IsDisposed) toast = new ToastForm();
                toast.Pop(msg, pt, hasCaret, area);
            } catch { }
        }));
    }
    static ToolStripMenuItem spellItem;
    static void SetNotify(bool on) {
        notifyOn = on;
        if (notifyItem != null) notifyItem.Checked = on;
        SaveSettings();
    }
    static void SetSpell(bool on) {
        spellOn = on;
        if (spellItem != null) spellItem.Checked = on;
        SaveSettings();
    }
    static void SaveSettings() {
        if (settingsPath == null) return;
        try { File.WriteAllText(settingsPath, "notify=" + (notifyOn ? "1" : "0") + Environment.NewLine + "spell=" + (spellOn ? "1" : "0") + Environment.NewLine); } catch { }
    }

    // ---------- מגש ----------
    static Icon MakeIcon(bool active) {
        using (var bmp = new Bitmap(32, 32))
        using (var g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            using (var b = new SolidBrush(active ? Color.FromArgb(0, 102, 204) : Color.Gray)) g.FillEllipse(b, 0, 0, 31, 31);
            using (var f = new Font("Segoe UI", 17, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
                g.DrawString("ע", f, Brushes.White, new RectangleF(0, 0, 32, 32), sf);
            IntPtr h = bmp.GetHicon();
            Icon ic = (Icon)Icon.FromHandle(h).Clone();
            DestroyIcon(h);
            return ic;
        }
    }
    static void SetPaused(bool p) {
        paused = p; ResetAll();
        Icon old = tray.Icon; tray.Icon = MakeIcon(!p); if (old != null) old.Dispose();
        tray.Text = p ? "HebFix - מושהה" : "HebFix - פעיל";
        pauseItem.Text = p ? "הפעל" : "השהה";
    }

    // ---------- הפעלה עם Windows (רק לפי בחירת המשתמש) ----------
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    static string runCmd;
    public static string LaunchCommand; // HebFix.exe: the command that starts it, for "Start with Windows"
    static ToolStripMenuItem autoItem;

    static bool AutoStartEnabled() {
        using (var k = Registry.CurrentUser.OpenSubKey(RunKey)) { return k != null && k.GetValue("HebFix") != null; }
    }
    static void SetAutoStart(bool on) {
        try {
            using (var k = Registry.CurrentUser.CreateSubKey(RunKey)) {
                if (on) k.SetValue("HebFix", runCmd); else k.DeleteValue("HebFix", false);
            }
        } catch (Exception ex) { MessageBox.Show(ex.Message, "HebFix"); }
        autoItem.Checked = AutoStartEnabled();
    }

    static void LoadLayouts() {
        int n = GetKeyboardLayoutList(0, null);
        var arr = new IntPtr[n]; GetKeyboardLayoutList(n, arr);
        foreach (var h in arr) {
            int lang = (int)((long)h & 0x3FF);
            if (lang == 0x0D && hklHe == IntPtr.Zero) hklHe = h;
            if (lang == 0x09 && hklEn == IntPtr.Zero) hklEn = h;
        }
    }

    static void Configure(int minL, bool rev, string[] excl, string dir) {
        minLetters = minL; reverse = rev;
        if (excl != null) foreach (var e in excl) excluded.Add(e);
        if (dir != null) {
            ignorePath = Path.Combine(dir, "ignore-words.txt");
            if (File.Exists(ignorePath)) foreach (var line in File.ReadAllLines(ignorePath)) { var w = line.Trim(); if (w.Length > 0) ignore.Add(w); } // באותיות גדולות = מילה שהוקלדה עם Caps Lock
            settingsPath = Path.Combine(dir, "settings.txt");
            if (File.Exists(settingsPath)) foreach (var line in File.ReadAllLines(settingsPath)) {
                // כבויים רק אם המשתמש כיבה
                if (line.Trim() == "notify=0") notifyOn = false;
                if (line.Trim() == "spell=0") spellOn = false;
            }
        }
    }

    public static void Run(string dir, int minL, bool rev, string[] excl) {
        bool created;
        using (var mutex = new Mutex(true, "Local\\HebFix_SingleInstance", out created)) {
            if (!created) { MessageBox.Show("HebFix כבר פועל.", "HebFix"); return; }
            if (!Spell.Init()) { MessageBox.Show("לא נמצא בודק איות לעברית או לאנגלית ב-Windows.", "HebFix"); return; }
            Configure(minL, rev, excl, dir);
            LoadLayouts();

            ui = new Control(); ui.CreateControl(); // מתקין SynchronizationContext של WinForms, ומשמש להצגת ההודעה

            var menu = new ContextMenuStrip();
            pauseItem = new ToolStripMenuItem("השהה", null, delegate { SetPaused(!paused); });
            menu.Items.Add(pauseItem);
            runCmd = LaunchCommand != null ? LaunchCommand : "\"" + Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe") + "\" -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File \"" + Path.Combine(dir, "HebFix.ps1") + "\"";
            autoItem = new ToolStripMenuItem("הפעל עם Windows", null, delegate { SetAutoStart(!autoItem.Checked); });
            autoItem.Checked = AutoStartEnabled();
            menu.Items.Add(autoItem);
            notifyItem = new ToolStripMenuItem("הודעה על תיקון", null, delegate { SetNotify(!notifyOn); });
            notifyItem.Checked = notifyOn;
            menu.Items.Add(notifyItem);
            spellItem = new ToolStripMenuItem("תיקון כתיב (אותיות דומות)", null, delegate { SetSpell(!spellOn); });
            spellItem.Checked = spellOn;
            menu.Items.Add(spellItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("יציאה", null, delegate { Application.ExitThread(); }));
            tray = new NotifyIcon(); tray.ContextMenuStrip = menu; tray.Visible = true;
            tray.DoubleClick += delegate { SetPaused(!paused); };
            SetPaused(false);

            kbProc = KbCallback; msProc = MsCallback;
            IntPtr mod = GetModuleHandle(null);
            kbHook = SetWindowsHookEx(13, kbProc, mod, 0);
            msHook = SetWindowsHookEx(14, msProc, mod, 0);
            if (kbHook == IntPtr.Zero) { tray.Visible = false; MessageBox.Show("Keyboard hook failed.", "HebFix"); return; }

            // אם ההפעלה האוטומטית פעילה אבל התיקייה זזה, מעדכנים את הנתיב
            if (autoItem.Checked) {
                using (var k = Registry.CurrentUser.OpenSubKey(RunKey)) {
                    if (k != null && (k.GetValue("HebFix") as string) != runCmd) SetAutoStart(true);
                }
            }
            tray.ShowBalloonTip(3000, "HebFix", autoItem.Checked
                ? "פועל. Ctrl+Shift+Space להמרה ידנית."
                : "פועל. להפעלה אוטומטית עם Windows: לחיצה ימנית על האייקון.", ToolTipIcon.Info);
            Application.Run();

            UnhookWindowsHookEx(kbHook); if (msHook != IntPtr.Zero) UnhookWindowsHookEx(msHook);
            tray.Visible = false; tray.Dispose();
        }
    }

    // ---------- בדיקות ----------
    public static string Simulate(string typed, bool engLayout, int minL) {
        if (!Spell.Init()) return "NO SPELL";
        minLetters = minL;
        var keys = new List<int>();
        foreach (char c in typed) keys.Add(CharToVk(c));
        int[] k = keys.ToArray();
        string eng = KeysToEng(k), heb = KeysToHeb(k);
        int t = Decide(eng, heb, engLayout, LetterCount(k));
        return t == 0 ? "-" : (t == 1 ? heb : eng);
    }
    // מילה כפי שהופיעה על המסך עם Caps Lock דולק: אות קטנה = Shift היה לחוץ
    public static string SimulateCaps(string screen, bool engLayout, int minL) {
        if (!Spell.Init()) return "NO SPELL";
        minLetters = minL;
        var keys = new List<int>();
        foreach (char c in screen) keys.Add(CharToVk(char.ToLowerInvariant(c)) | CP | (char.IsLower(c) ? SH : 0));
        return SimKeys(keys.ToArray(), engLayout, screen);
    }
    // Caps Lock נלחץ באמצע מילה: אות גדולה = Caps היה דולק, אות עברית או אות קטנה = מקש רגיל
    public static string SimulateMixed(string screen, bool engLayout, int minL) {
        if (!Spell.Init()) return "NO SPELL";
        minLetters = minL;
        var keys = new List<int>();
        foreach (char c in screen) {
            char e = HebKeys.IndexOf(c) >= 0 && c != ',' && c != '.' ? HebToEng(c) : char.ToLowerInvariant(c);
            keys.Add(CharToVk(e) | (char.IsUpper(c) ? CP : 0));
        }
        return SimKeys(keys.ToArray(), engLayout, screen);
    }
    // מילה שהוקלדה בפריסה עברית, כל המסלול של מילה רגילה: תיקון פריסה ואז תיקון כתיב
    public static string SimulateHeb(string typed, int minL) {
        if (!Spell.Init()) return "NO SPELL";
        minLetters = minL;
        var keys = new List<int>();
        foreach (char c in typed) keys.Add(CharToVk(HebToEng(c)));
        int[] k = keys.ToArray();
        bool spelled;
        string r = DecidePlain(KeysToEng(k), KeysToHeb(k), false, LetterCount(k), out spelled);
        return r == null ? "-" : (spelled ? "spell:" : "") + r;
    }
    static string SimKeys(int[] k, bool engLayout, string screen) {
        int kind = CapsKind(k);
        if (kind == 0 || kind == 3) return "-";
        string shown = ScreenOf(k, !engLayout);
        if (shown != screen) return "BAD SCREEN " + shown;
        return DecideCaps(kind, k, engLayout, screen) ?? "-";
    }
}
}
'@

if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process powershell.exe -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"") -WindowStyle Hidden
    return
}

Add-Type -TypeDefinition $code -ReferencedAssemblies System.Windows.Forms, System.Drawing -Language CSharp
if ($env:HEBFIX_TEST) { return }
[HebFixNS.App]::Run($PSScriptRoot, $MinLetters, $ReverseToo, [string[]]$ExcludedProcesses)
