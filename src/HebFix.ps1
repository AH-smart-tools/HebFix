# HebFix __VERSION__
# HebFix - תיקון אוטומטי של עברית שהוקלדה במקלדת אנגלית (ולהפך)
# וגם תיקון כתיב בסגנון מקלדת טלפון: תיקון למילה הסבירה ביותר וחלון הצעות בתחתית המסך
# הכל רץ מקומית: בדיקת האיות של Windows, ללא כתיבת הקלדות לדיסק. רשת: רק בדיקת עדכונים שבועית, ורק אם המשתמש הסכים.
#
# הפעלה:
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File HebFix.ps1
#
# קיצור מקשים: Ctrl+Shift+Space
#   - באמצע מילה: ממיר את המילה הנוכחית
#   - מיד אחרי תיקון אוטומטי: מבטל אותו (והמילה נכנסת לרשימת ההתעלמות)
#   - מיד אחרי מילה שלא תוקנה: ממיר אותה
#   - אחרת: ממיר את הטקסט המסומן

# פנימי: הסקריפט מעביר את המתג לעצמו כשהוא מפעיל את עצמו מחדש
param([switch]$NoConsole)

# ---------- הגדרות ----------
$MinLetters = 2          # מינימום אותיות במילה לתיקון אוטומטי
$ReverseToo = $true      # לתקן גם אנגלית שהוקלדה במקלדת עברית
$ExcludedProcesses = @('KeePass', 'KeePassXC', '1Password', 'Bitwarden', 'mstsc', 'vmconnect')
# -----------------------------

# מקיצור דרך או ממפתח Run התהליך עלול להתארח בחלון של Windows Terminal, וסגירת החלון סוגרת את HebFix.
# לכן מפעילים מחדש בלי חלון (CREATE_NO_WINDOW) ויוצאים, עוד לפני ההידור האיטי.
# בלי -ExecutionPolicy: מדיניות שניתנה בשורת הפקודה עוברת לתהליך הבן דרך PSExecutionPolicyPreference
if (-not $env:HEBFIX_TEST -and -not $NoConsole) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $psi.Arguments = "-NoProfile -STA -WindowStyle Hidden -File `"$PSCommandPath`" -NoConsole"
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.WorkingDirectory = $PSScriptRoot
        [void][System.Diagnostics.Process]::Start($psi)
        exit 0
    } catch { } # לא הצליח: ממשיכים בתהליך הנוכחי
}

$code = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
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
    [PreserveSig] int Suggest([MarshalAs(UnmanagedType.LPWStr)] string word, out System.Runtime.InteropServices.ComTypes.IEnumString v);
}
[ComImport, Guid("B7C82D61-FBE8-4B47-9B27-6C0D2E0DE0A3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISpellingError {
    [PreserveSig] int get_StartIndex(out uint v);
    [PreserveSig] int get_Length(out uint v);
    [PreserveSig] int get_CorrectiveAction(out int v);
    [PreserveSig] int get_Replacement([MarshalAs(UnmanagedType.LPWStr)] out string v);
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
    // מה בודק האיות של Windows ממליץ למילה באנגלית: 0 כלום, 1 הצעות (ברשימה), 2 החלפה ודאית (replacement), 3 מחיקה
    public static int EnAdvise(string w, out string replacement, List<string> suggestions) {
        replacement = null;
        int action = 0;
        IEnumSpellingError e;
        if (en.Check(w, out e) != 0 || e == null) return 0;
        IntPtr p;
        if (e.Next(out p) == 0 && p != IntPtr.Zero) {
            try {
                var err = (ISpellingError)Marshal.GetObjectForIUnknown(p);
                err.get_CorrectiveAction(out action);
                if (action == 2) err.get_Replacement(out replacement);
                Marshal.ReleaseComObject(err);
            } catch { action = 0; }
            Marshal.Release(p);
        }
        Marshal.ReleaseComObject(e);
        if (action == 1 && suggestions != null) {
            System.Runtime.InteropServices.ComTypes.IEnumString es;
            if (en.Suggest(w, out es) == 0 && es != null) {
                var one = new string[1];
                for (int i = 0; i < 8 && es.Next(1, one, IntPtr.Zero) == 0; i++) suggestions.Add(one[0]);
                Marshal.ReleaseComObject(es);
            }
        }
        return action;
    }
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
        if (vk == 0x20 || vk == 0x0D || vk == 0x09 || vk == 0xDE || vk == 0xBF || vk == 0xDB || vk == 0xDD || vk == 0xC0) return true;
        // עם Shift: ! : ( ) < > (בלי Shift אלה אותיות בעברית או ספרות)
        return shift && (vk == 0x31 || vk == 0xBA || vk == 0x39 || vk == 0x30 || vk == 0xBC || vk == 0xBE);
    }
    public static bool IsTerminatorForTest(int vk, bool shift) { return IsTerminator(vk, shift); }
    // התו שמקש הסיום מייצר בכל פריסה (null = Enter/Tab)
    static string TermChar(int vk, bool shift, bool heb) {
        switch (vk) {
            case 0x20: return " ";
            case 0xDE: return shift ? "\"" : (heb ? "," : "'");
            case 0xBF: return shift ? "?" : (heb ? "." : "/");
            case 0x31: return "!";
            case 0xBA: return ":";
        }
        // סוגריים וכו': null = המקש עצמו נשלח מחדש (בעברית הסוגריים הפוכים)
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
        if (ignore.Contains(eng) || SkipRude(eng, heb)) return 0;
        if (engLayout) {
            if (letters < minLetters || TechWord(eng, heb)) return 0;      // ssh, sudo, api נשארים
            if (!EnValid(eng) && !EnCommon.Contains(eng) && ValidHeb(heb) && !EnglishTypo(eng, heb)) return 1; // EnCommon: june (בודק האיות מקבל רק June)
            // akh -> שלי: מילה עברית שכיחה מאוד, ובאנגלית זה לא מילה נפוצה (בודק האיות מקבל גם akh)
            if (eng.Length >= 3 && IsLetters(eng) && !EnCommon.Contains(eng) && Freq(FixFinals(heb)) >= VeryCommonHeb && (IsMine(heb) || Spell.HeOk(heb))) return 1;
        } else if (reverse) {
            if (IsMine(heb)) return 0; // מילה מהמילון שלי לא הופכת לאנגלית
            if (letters >= Math.Max(minLetters, 3) && EnValid(eng)) {
                if (FinalInside(heb)) return 2; // אות סופית באמצע: כמעט תמיד פריסה שגויה (כרםצ -> from)
                // שגיאת כתיב בעברית לא הופכת לאנגלית (אוא -> אבוא ולא tut), אלא אם זו מילה אנגלית נפוצה
                if (!Spell.HeOk(heb) && ((EnCommon.Contains(eng) && IsLetters(eng)) || !NearHebWord(heb))) return 2;
            }
        }
        return 0;
    }
    const int VeryCommonHeb = 50000; // שכיחות (ברשימה) של מילה עברית נפוצה מאוד: שלי, הכל, וזה
    const int TechKeepFreq = 3000;   // קיצור טכני נשאר, אלא אם בעברית זו מילה שכיחה (nfl = מכך)
    // פקודות ומונחים טכניים שנכתבים באותיות קטנות (בנוסף לראשי התיבות)
    static readonly HashSet<string> TechWords = new HashSet<string>((
        "sudo apt pip yum brew curl wget grep chmod chown bash zsh vim nano sed awk cmd exe dll ping ipconfig " +
        "localhost admin root wifi linux ubuntu debian docker kubectl regex nginx npx yarn node java js ts py").Split(' '));
    static bool TechWord(string eng, string heb) {
        if (eng.Length < 2 || !(Acronyms.Contains(eng) || TechWords.Contains(eng))) return false;
        if (eng.Length == 2 && !TechWords.Contains(eng)) return false; // cv = בה: שתי אותיות נשארות להמרה רגילה
        return Freq(FixFinals(heb)) < TechKeepFreq;
    }
    // מילה תקינה בעברית שהוקלדה באנגלית: מהמילון שלי, או שבודק האיות מקבל אותה והיא לא נראית כמו סיסמה
    static bool ValidHeb(string heb) { return IsMine(heb) || (Spell.HeOk(heb) && PlausibleHeb(heb)); }
    // אות סופית שלא בסוף המילה
    static bool FinalInside(string heb) {
        for (int i = 0; i < heb.Length - 1; i++) if (Finals.IndexOf(heb[i]) >= 0) return true;
        return false;
    }
    // מחרוזת שנראית כמו סיסמה ולא כמו עברית: גרש אחרי אות שאין בה גרש, או מילה ארוכה שלא מופיעה בשום רשימת שכיחות
    static bool PlausibleHeb(string heb) {
        for (int i = 0; i < heb.Length; i++)
            if (heb[i] == '\'' && (i == 0 || "גזצץת".IndexOf(heb[i - 1]) < 0)) return false;
        string w = FixFinals(heb.Replace("'", ""));
        if (freq.Count > 0 && w.Length >= 5 && Freq(w) == 0 && !IsLoan(w)) return false;
        return true;
    }
    // במרחק טעות אחת יש מילה עברית שכיחה (אוא -> או, אבוא)
    const int NearHebFreq = 1000;
    static bool NearHebWord(string heb) {
        foreach (char c in heb) if (!IsHebLetter(c)) return false;
        if (heb.Length < 3) return false;
        foreach (Cand c in Candidates(heb)) if (c.Kind != Edit.Final && Freq(c.Word) >= NearHebFreq) return true;
        return false;
    }
    // 1,500 המילים הנפוצות באנגלית (wordfreq, מ-3 אותיות). מילה כזו שהוקלדה בעברית מומרת לאנגלית גם כשהיא דומה למילה עברית
    const string EnCommonList = "the and for that you with this was are have not but from your all his they one can will just like about out what has when more were who had their there her which time get been would she new people how some also them now other its our than good only after first him into know see two make over think any then could back these want because well said way most much very where even should may here need really did right work year years being day too going before off why made still take got many never those life say world down great through last while best such love man home long look something use same used both every come part state three around between always better find help high little old since another does own things under during game thing give house place school again next each without against end found must show big feel sure team ever family keep might please put money free second someone away left number city days lot name night play until company doing few let real called different having set thought done however getting god government group looking public top women business care start system times week already anything case nothing person today change enough everything full live making point read told yet bad four hard mean once support tell including music power seen states stop water based believe call head men national small took white came far job side though try went yes actually american later less line order party run says service country open season thank children everyone general trying united using area black following law makes together war whole car face five kind maybe per president story working course games health hope important least means news within able book early friends information local post thanks video young ago others social talk court fact given guys half hand level mind often single become body coming control death food guy hours office pay problem south true almost history known large lost research room several started taking university win wrong along anyone else girl john matter pretty remember air bit friend hit needs nice playing probably saying understand yeah york class close comes idea international looks past possible wanted cause due happy human members months move question series wait woman ask community data late leave north saw special watch either future light low million morning police short stay taken age buy deal rather reason red report soon third turn whether among check development form further heart minutes myself services yourself act although asked child fire fun living major media phone players art behind building easy gonna market near non plan political quite six talking west works according available education final former front kids list ready sometimes son street bring college current example experience heard london meet program type baby chance father march process song study word across action clear gave gets himself month outside self students words board cost cut field held instead main moment mother road seems thinking town wants department energy fight fine force hear issue played points price rest results running shows space summer term wife america beautiful date goes killed land miss project shot site strong account especially eyes include june parents period position record similar total above club common died film happened knew lead likely military perfect personal security share won april center county couple dead english happen hold industry inside issues online player private problems return rights sense star test view weeks break british companies event higher hour member middle needed present result sorry takes training wish answer boy design finally girls gold gone guess interest july king learn policy society added alone average bank brought certain church east hands hot longer medical movie original park performance press received role sent themselves tried worked worth areas became bill books cool director exactly giving ground meeting provide questions relationship september sound source usually value evidence follow lives official production rate reading round save stand stuff tax whatever amount blue countries david drive eat fall fast federal feeling felt green league management match model picture size step trust central changes england forward groups hey key mom page paid range review science trade upon various attention brother cannot character chief cup football hate james led looked lower natural october property quality send style vote amazing august blood china complete dog economic hell involved itself language lord november oil related serious stage terms title add article attack born decided decision enjoy entire french january kill met perhaps poor release situation technology turned website written choice code considered continue council cover currently door election european events financial foreign hair increase legal lose michael pick race seem seven sign simple simply staff super union walk washington bed began built career changed crazy daily daughter december die difficult figure hospital knows loss modern ones paper parts popular published safe starting systems version voice whose writing army australia earth forget goal huge internet listen okay practice rules sea sir success towards waiting ways access base below created deep followed lol mark missing offer pass professional released risk schools sleep table ten truth ball box build card cases dark district europe george india mine minister note percent piece products recent seeing straight visit wall wanna wrote allowed boys culture etc fans february gives growth included married officer pain paul places respect response river rock shall speak specific standard tonight write album century charge cold create effect eight except eye funny limited moving network peace provided recently required sales spent store student tomorrow track via watching weight addition ahead allow anti association beat brown capital chinese committee conference difference double expect gas island moved normal plans population potential pressure radio russian station text treatment western beginning california campaign certainly completely content credit cross described despite female focus husband ice individual interesting join kept leading loved message miles nearly particular previous quickly region reported section sort speed travel consider contact drop fair feet jesus kid link positive sale throughout tour welcome absolutely additional beyond conditions earlier extra forces immediately jobs leaving minute nature numbers quick sell significant studies unless winning agree canada clean computer construction episode favorite income justice levels manager movement photo posted safety san scene sold sounds spend statement sun teams ability announced asking calling coach collection continued costs definitely designed expected friday gun happens heavy includes knowledge particularly search subject train wide wow author centre claim dad developed fear fit generally german global goals gotta hotel interested judge lady leader letter lines material named nobody opportunity plus pre product regular secretary sister stories unit workers annual anymore bar battle brain contract degree families features finished floor france growing hurt image insurance majority meant opening opinion physical pro reach rule seriously sports stupid successful active administration approach australian biggest cancer civil dance defense direction independent master none reasons russia ship stock trump weekend wonder worst africa awesome band beach cash clearly commercial compared effort ended fan fighting imagine impact lack latest learning multiple older operation organization passed pictures protect secret senior spring sunday telling wear activities address analysis anyway bought calls choose christmas color commission competition details direct dream easily finish grand increased indian literally luck marriage names necessary patients resources rich skin speaking supposed sweet thus touch yesterday caught closed congress damage directly disease doctor doubt drink driving established facebook feels fish gay germany glad greater grow largest machine notice overall planning professor programs records reports shown sit trip associated basic captain carry cars crime effective effects explain fully highly holding japan laws male mrs parties plant reality smith spot texas winter worse advice agreement award block broken caused challenge characters christian comment equipment eventually helped holy killing lived lots nation otherwise peter prices primary purpose rates responsible shop showing sick teacher theory uses william agency avoid camera catch cell coast comments drug economy environment executive foot hall mass meaning mission nine officers operations politics pop produced ran saturday status therefore trial truly weather activity app application claims coffee complex condition division evening flight freedom google heat highest interview library located location murder obama offered putting queen seconds showed sitting standing stars walking accept actual appear attempt broke channel distance eating exchange fat fell finding glass learned losing mobile northern opened placed powerful prior protection reached receive religious ride robert royal screen serve signed slow species speech traffic tree types wearing whom wonderful agreed airport animals appears begin benefits bottom cities demand engine everybody famous ideas investment keeping lie notes partner plays raised runs sad solution songs sources southern square stopped structure thomas traditional twice wind worry americans appeared becomes brand bus cent chicago count covered critical digital forced fourth fresh lake mental mentioned missed mostly mouth owner photos previously realize remain scale score separate smart starts surface throw tom totally twitter views wedding acting actions african arms benefit budget click estate failed faith fashion feature fund generation hearing hill jack larger louis metal mid";
    static readonly HashSet<string> EnCommon = new HashSet<string>(EnCommonList.Split(' '));

    // מילה רגילה (בלי Caps Lock): תיקון פריסה, ואם לא היה כזה, תיקון כתיב.
    // מחזיר את התיקון האוטומטי או null. sr = תוצאת בדיקת הכתיב (הצעות לחלון), או null
    static string DecidePlain(string eng, string heb, bool engLayout, int letters, string prev, string pp, string term, out SpellResult sr) {
        sr = null;
        if (SkipRude(eng, heb)) return null;
        // ן באמצע מילה: כמעט תמיד ו שהוקלדה במקש הסמוך (אןלי -> אולי, ןלא -> ולא). מתקנים לפני ההמרה לאנגלית, אבל לא כשהמקשים הם מילה נפוצה באנגלית או מילה מ-NunEnglish (כןס = fix): הפרטים ב-NunToVav
        if (!engLayout && spellOn && !ignore.Contains(eng)) {
            string v = NunToVav(eng, heb);
            if (v != null) { sr = new SpellResult(); sr.Options.Add(v); if (autoFixOn) sr.Fix = v; return sr.Fix; }
        }
        int t = Decide(eng, heb, engLayout, letters);
        if (t != 0) return t == 1 ? heb : eng;
        if (engLayout) {
            if (!enOn || !spellOn || !enHere || ignore.Contains(eng)) return null;
            sr = EnglishCheck(eng, prev, pp, term);
            return sr == null ? null : sr.Fix;
        }
        if (!spellOn || ignore.Contains(eng)) return null;
        sr = SpellCheck(heb, prev, pp, term);
        return sr == null ? null : sr.Fix;
    }

    // ו שהוקלדה כ-ן: רק אם יוצאת מילה מרשימת השכיחות (בודק האיות מקבל גם איוד, כוראה), אם אין מילה עם נ
    // שנפוצה ממנה בהרבה (כןראה -> כנראה). מילה באנגלית שהוקלדה בפריסה העברית: מילה נפוצה (this) תמיד גוברת. מילה תקינה אחרת
    // (בודק האיות מקבל גם vit, gis, sis) גוברת רק אם היא ב-NunEnglish (fix, disk, virus), מונח טכני או ראשי תיבות,
    // או שהקריאה בעברית נדירה. אחרת המילה העברית הנפוצה גוברת: הןא -> הוא, עןד -> עוד, דןד -> דוד
    const int NunVavMinFreq = 30, NunVavNunRatio = 20, NunVavBeatsEnglish = 500;
    // מילים באנגלית שנפוצות מספיק כדי לגבור, גם כשהקריאה בעברית (כוס, גודל) נפוצה
    static readonly HashSet<string> NunEnglish = new HashSet<string>((
        "birth fix iii jail kim tip tim tie rid virus hire rio isis nail cia disk rico irs bids rig ivan rim kirk pier iso hid vip " +
        "prix pinch iris pike chic dim tis pies sid erie dir itv airs kiev fir xii xiii rink vid arid itch sikh pip dia ict siri").Split(' '));
    static string NunToVav(string eng, string heb) {
        string v = NunCandidate(eng, heb);
        return v == null || NunEnglishWins(eng, v) ? null : v;
    }
    // הקריאה בעברית עם ו, בלי להחליט מול האנגלית (null אם אין כזו)
    static string NunCandidate(string eng, string heb) {
        int last = heb.Length - 1;
        int f = heb.IndexOf('ן');
        if (last < 2 || f < 0 || f == last || IsMine(heb)) return null; // שתי אותיות (ip, im) נשארות
        var a = heb.ToCharArray();
        for (int i = 0; i < last; i++) if (a[i] == 'ן') a[i] = 'ו';
        string v = new string(a);
        if (!Spell.HeOk(v) || Rude(v) || Freq(v) < NunVavMinFreq) return null;
        string n = FixFinals(heb);
        if (Spell.HeOk(n) && Freq(n) >= (long)NunVavNunRatio * Freq(v)) return null;
        return v;
    }
    static bool NunEnglishWins(string eng, string v) {
        if (IsLetters(eng) && EnCommon.Contains(eng)) return true;
        if (!EnValid(eng)) return false;
        string w = eng.TrimEnd(';', ',', '.'); // ראשי תיבות רק בלי סימן פיסוק: ןאת (it,) היא ואת
        return NunEnglish.Contains(w) || Acronyms.Contains(eng) || TechWords.Contains(eng) || Freq(v) < NunVavBeatsEnglish;
    }

    // ---------- כןס: fix או כוס? לפי המילה הבאה ----------
    // כשהאנגלית ניצחה, זוכרים למילה אחת את שתי הקריאות. אם המילה הבאה היא עברית שבאה הרבה אחרי הקריאה
    // בעברית ("כוס מים", "עורך דין"), מחליפים את שתי המילים. "fix the bug" ו-"fix בקובץ" נשארים
    const double NunNextLift = 30; // פי כמה המילה שכיחה יותר אחרי הקריאה בעברית מאשר בדרך כלל
    // מילים שמתארות גם את המונח באנגלית ("fix ראשון", "air שחור", "sir חדש"): לא ראיה לעברית
    static readonly HashSet<string> NunNextSkip = new HashSet<string>((
        "ראשון שני שלישי רביעי חמישי שישי ששי שביעי שמיני אחרון חדש ישן גדול קטן מלא אחר נוסף שלם צעיר שחור לבן " +
        "עליה עליהם אליה").Split(' '));
    // האם המילה שהומרה עכשיו לאנגלית היא מקרה כזה: מחזיר את הקריאה בעברית, או null. בודק איות, לכן מחוץ ל-hook
    static string NunPending(string eng, string heb) {
        return spellOn && autoFixOn ? NunCandidate(eng, heb) : null;
    }
    // המילה העברית שעומדת על המסך בסוף המילה הבאה, או null. fix ו-sr = מה ש-DecidePlain החזיר לה
    static string NunNextWord(bool engLayout, string heb, string fix, SpellResult sr) {
        if (sr != null && sr.PrevFix != null) return null;
        if (engLayout) return fix == heb && sr == null ? heb : null; // הוקלדה בפריסה האנגלית והומרה לעברית
        if (fix == null) return heb;                                 // הוקלדה בעברית ונשארה
        return sr != null ? fix : null;                              // תוקן לה הכתיב (בלי sr: הומרה לאנגלית)
    }
    // ראיה מצמדי המילים ש-n באה אחרי v. מילים נפוצות מאוד (של, על, את, הזה, לא) באות אחרי הכל
    static bool NunNextHeb(string v, string n) {
        int sp = n.IndexOf(' '); if (sp >= 0) n = n.Substring(0, sp); // מילה שפוצלה לשתיים: לפי הראשונה
        if (n.Length < 2 || ignore.Contains(v + " " + n) || NunNextSkip.Contains(n) || Freq(n) >= VeryCommonHeb) return false;
        double c = PairCount(v, n);
        return c > 0 && c / PairTotal(v) >= NunNextLift * pairInto[PairId(n)] / pairIntoAll;
    }

    // ---------- אנגלית: כתיב ודקדוק בסיסי ----------
    // רק מילה שהוקלדה בפריסה האנגלית בלי Shift: מילה עם אות גדולה היא כנראה שם, ולא מגיעה לכאן.
    // לא בעורכי קוד ובטרמינלים. כתיב: רק החלפה ש-Windows מגדיר כוודאית (teh -> the), רשימה קבועה (dont -> don't),
    // או הצעה אחת קרובה באות אחת שהיא מילה נפוצה. דקדוק: צירופים קבועים עם שתי המילים הקודמות (have ate -> have eaten).
    // המילים הקודמות באנגלית נשמרות בזיכרון בלבד, כמו בעברית, ונמחקות בלחיצת עכבר או במעבר חלון
    static bool enOn = true;
    static volatile bool enHere = true;
    static string prevEn, prevEnPrev;
    static readonly HashSet<string> CodeApps = new HashSet<string>((
        "code code-insiders devenv windowsterminal wt openconsole powershell pwsh powershell_ise cmd conhost " +
        "idea64 pycharm64 rider64 webstorm64 clion64 goland64 phpstorm64 datagrip64 rubymine64 studio64 notepad++ sublime_text " +
        "putty kitty mintty alacritty wezterm-gui cursor windsurf zed vim nvim gvim emacs ssms azuredatastudio postman winscp").Split(' '),
        StringComparer.OrdinalIgnoreCase);
    static bool CodeApp(IntPtr fg) {
        uint pid; GetWindowThreadProcessId(fg, out pid);
        string name;
        if (!pidNames.TryGetValue(pid, out name)) {
            try { name = Process.GetProcessById((int)pid).ProcessName; } catch { name = ""; }
            pidNames[pid] = name;
        }
        return CodeApps.Contains(name);
    }
    // תיקונים קבועים: מילים בלי גרש, i קטנה, מילים מחוברות
    static readonly Dictionary<string, string> EnFixed = new Dictionary<string, string> {
        { "i", "I" }, { "im", "I'm" }, { "ive", "I've" }, { "dont", "don't" }, { "cant", "can't" }, { "wont", "won't" },
        { "doesnt", "doesn't" }, { "didnt", "didn't" }, { "isnt", "isn't" }, { "wasnt", "wasn't" }, { "arent", "aren't" },
        { "werent", "weren't" }, { "couldnt", "couldn't" }, { "shouldnt", "shouldn't" }, { "wouldnt", "wouldn't" },
        { "havent", "haven't" }, { "hasnt", "hasn't" }, { "hadnt", "hadn't" }, { "youre", "you're" }, { "theyre", "they're" },
        { "thats", "that's" }, { "whats", "what's" }, { "theres", "there's" }, { "alot", "a lot" }, { "icecream", "ice cream" },
        { "infact", "in fact" }, { "atleast", "at least" }, { "eachother", "each other" }, { "everytime", "every time" }, { "aswell", "as well" },
        // שגיאות הקלדה נפוצות באנגלית (רשימה סגורה: רק הן חוסמות המרה לעברית)
        { "teh", "the" }, { "adn", "and" }, { "hte", "the" }, { "taht", "that" }, { "thier", "their" }, { "wiht", "with" }, { "freind", "friend" }, { "freinds", "friends" }, { "wierd", "weird" }, { "recieve", "receive" }, { "recieved", "received" }, { "reciept", "receipt" }, { "becuase", "because" }, { "beacuse", "because" }, { "becasue", "because" }, { "definately", "definitely" }, { "definatly", "definitely" }, { "seperate", "separate" }, { "seperately", "separately" }, { "untill", "until" }, { "tommorow", "tomorrow" }, { "tomorow", "tomorrow" }, { "tommorrow", "tomorrow" }, { "accross", "across" }, { "occured", "occurred" }, { "occurence", "occurrence" }, { "begining", "beginning" }, { "beleive", "believe" }, { "acheive", "achieve" }, { "adress", "address" }, { "agressive", "aggressive" }, { "apparantly", "apparently" }, { "arguement", "argument" }, { "basicly", "basically" }, { "buisness", "business" }, { "calender", "calendar" }, { "collegue", "colleague" }, { "comming", "coming" }, { "commited", "committed" }, { "completly", "completely" }, { "concious", "conscious" }, { "enviroment", "environment" }, { "existance", "existence" }, { "finaly", "finally" }, { "foriegn", "foreign" }, { "goverment", "government" }, { "grammer", "grammar" }, { "happend", "happened" }, { "immediatly", "immediately" }, { "independant", "independent" }, { "knowlege", "knowledge" }, { "neccessary", "necessary" }, { "necesary", "necessary" }, { "noticable", "noticeable" }, { "occassion", "occasion" }, { "posession", "possession" }, { "prefered", "preferred" }, { "publically", "publicly" }, { "realy", "really" }, { "reccomend", "recommend" }, { "recomend", "recommend" }, { "refered", "referred" }, { "relevent", "relevant" }, { "responsability", "responsibility" }, { "succesful", "successful" }, { "successfull", "successful" }, { "suprise", "surprise" }, { "truely", "truly" }, { "wich", "which" }, { "whcih", "which" }, { "woudl", "would" }, { "shoudl", "should" }, { "coudl", "could" }, { "jsut", "just" }, { "knwo", "know" }, { "thsi", "this" }, { "tihs", "this" }, { "waht", "what" }, { "yuo", "you" }, { "yoru", "your" }, { "abotu", "about" }, { "problme", "problem" }, { "mesage", "message" }, { "emial", "email" }, { "pleae", "please" }, { "plase", "please" }, { "thnks", "thanks" }, { "thansk", "thanks" }, { "chekc", "check" }, { "sned", "send" }, { "recived", "received" }, { "attahced", "attached" }, { "attachement", "attachment" }, { "managment", "management" }, { "maintainance", "maintenance" }, { "maintenence", "maintenance" }, { "accomodate", "accommodate" }, { "acommodate", "accommodate" }, { "accesible", "accessible" }, { "sucess", "success" }, { "proccess", "process" }, { "pasword", "password" }, { "passowrd", "password" }, { "securty", "security" }, { "secuirty", "security" }, { "netwrok", "network" }, { "compnay", "company" }, { "comapny", "company" }, { "cleint", "client" }, { "meetign", "meeting" }, { "metting", "meeting" }, { "schedual", "schedule" }, { "shedule", "schedule" }, { "wensday", "wednesday" }, { "tuesdy", "tuesday" }, { "thrusday", "thursday" }, { "febuary", "february" }
    };
    // have ate -> have eaten: צורת העבר של פעלים חריגים אחרי have/has/had
    static readonly Dictionary<string, string> Participle = new Dictionary<string, string> {
        { "ate", "eaten" }, { "went", "gone" }, { "did", "done" }, { "saw", "seen" }, { "gave", "given" }, { "took", "taken" },
        { "wrote", "written" }, { "ran", "run" }, { "came", "come" }, { "began", "begun" }, { "drank", "drunk" }, { "swam", "swum" },
        { "sang", "sung" }, { "rang", "rung" }, { "broke", "broken" }, { "spoke", "spoken" }, { "chose", "chosen" },
        { "forgot", "forgotten" }, { "knew", "known" }, { "grew", "grown" }, { "threw", "thrown" }, { "drove", "driven" },
        { "rode", "ridden" }, { "flew", "flown" }, { "fell", "fallen" }, { "stole", "stolen" }, { "wore", "worn" }, { "tore", "torn" },
        { "hid", "hidden" }, { "shook", "shaken" }, { "froze", "frozen" }, { "woke", "woken" }, { "sank", "sunk" }, { "shrank", "shrunk" },
        { "blew", "blown" }, { "drew", "drawn" }, { "mistook", "mistaken" }, { "forgave", "forgiven" }, { "undertook", "undertaken" }
    };
    static readonly HashSet<string> HaveWords = new HashSet<string> { "have", "has", "had", "ve" } /* I've: הגרש מסיים מילה, נשאר ve */;
    static readonly HashSet<string> HaveAdverbs = new HashSet<string> { "not", "never", "already", "just", "ever", "also", "finally", "recently", "always" };
    static readonly HashSet<string> OfModals = new HashSet<string> { "could", "should", "would", "must", "might" };
    // a/an: לפי האות הראשונה, עם חריגים. מילים שמתחילות ב-u לא נוגעים (a university, an umbrella)
    static readonly HashSet<string> AnSilentH = new HashSet<string> { "hour", "hours", "honest", "honestly", "honor", "honour", "honorable", "heir" };
    // מילים שלא באות אחרי תווית: ה-a שלפניהן היא אות או שם (option a and b, vitamin a is), לא מתקנים ל-an
    static readonly HashSet<string> NotAfterArticle = new HashSet<string>((
        "a i an and or is in if it its as are at of on am any all into onto over under after also about above around " +
        "across along again against ago ahead already although always among another either each else except equals etc " +
        "instead otherwise our").Split(' '));
    // could of gone -> could have gone: מתקנים רק כשאחרי of באה צורת עבר (לא could of course). בלי שמות עצם ב-ed
    static readonly HashSet<string> OtherParticiples = new HashSet<string>((
        "been had made got gotten said told left found kept lost sent bought brought thought caught taught felt met paid " +
        "put read won heard held built spent slept understood become meant sold stood sat led fed fled shot dug hung stuck " +
        "struck swung lent laid shown sworn hit cut set let shut hurt cost quit slid dealt bred sped").Split(' '));
    static readonly HashSet<string> NotParticipleEd = new HashSet<string>((
        "need feed seed speed indeed bleed breed greed weed reed deed heed creed steed tweed proceed succeed exceed " +
        "shed sled shred hundred sacred naked wicked kindred infrared embed biped moped").Split(' '));
    static bool LooksParticiple(string w) {
        if (OtherParticiples.Contains(w) || Participle.ContainsKey(w) || Participle.ContainsValue(w)) return true;
        return w.Length >= 4 && w.EndsWith("ed") && !NotParticipleEd.Contains(w);
    }
    static bool NeedsAn(string w) {
        if (AnSilentH.Contains(w)) return true;
        char c = w[0];
        if (c != 'a' && c != 'e' && c != 'i' && c != 'o') return false;
        return !(w.StartsWith("one") || w.StartsWith("once") || w.StartsWith("eu") || w.StartsWith("ewe"));
    }
    static bool NeedsA(string w) {
        char c = w[0];
        if ("aeiou".IndexOf(c) >= 0 || AnSilentH.Contains(w)) return false;
        if (Acronyms.Contains(w)) return false; // an fbi: ראשי תיבות נשארים
        // an mri, an llm, an sla: ראשי תיבות שלא ברשימה. מתקנים רק מילה של 4 אותיות ומעלה או נפוצה, ועם תנועה
        return (w.Length >= 4 || EnCommon.Contains(w)) && w.IndexOfAny("aeiouy".ToCharArray()) >= 0;
    }
    // מרחק עריכה 1: החלפה, הוספה, מחיקה או החלפת שתי אותיות סמוכות
    static bool Dist1(string a, string b) {
        if (a == b) return false;
        int la = a.Length, lb = b.Length;
        if (Math.Abs(la - lb) > 1) return false;
        int i = 0; while (i < la && i < lb && a[i] == b[i]) i++;
        if (la == lb) {
            if (a.Substring(i + 1) == b.Substring(i + 1)) return true;
            return i + 1 < la && a[i] == b[i + 1] && a[i + 1] == b[i] && a.Substring(i + 2) == b.Substring(i + 2);
        }
        return la > lb ? a.Substring(i + 1) == b.Substring(i) : a.Substring(i) == b.Substring(i + 1);
    }
    // טעות הקלדה באנגלית מהרשימה הסגורה (teh, dont): לא להמיר לעברית, גם אם האותיות יוצרות מילה עברית
    // רק הרשימה הסגורה (הצעות של Windows הופכות גם עברית לאנגלית: cuer = בוקר), ורק אם בעברית זו לא מילה נפוצה (adn = שגם, yuo = טום)
    static bool EnglishTypo(string eng, string heb) {
        if (!enOn || !spellOn || !enHere || !IsLetters(eng)) return false;
        return EnFixed.ContainsKey(eng) && !IsMine(heb) && Freq(FixFinals(heb)) < 1000;
    }
    // התיקון הוודאי מתוך ההצעות של Windows: ההצעה הראשונה היא החלפת שתי אותיות סמוכות (teh -> the),
    // או שיש הצעה אחת בלבד והיא קרובה (recieve -> receive). אחרת null
    static string SureEnFix(string w, List<string> sugg) {
        if (sugg.Count == 0 || !Regex.IsMatch(sugg[0], "^[a-z']+$")) return null;
        string top = sugg[0];
        // רק למילה נפוצה, ולא מילה נפוצה בעצמה: רצף אקראי (סיסמה) לא "מתוקן" למילה נדירה (xrlvm -> xylem)
        if (w.Length < 4 || !EnCommon.Contains(top) || EnCommon.Contains(w) || British(w, top)) return null;
        if (Swapped(w, top)) return top;
        if (sugg.Count == 1 && w.Length >= 4 && EditDist(w, top) <= 2) return top;
        return null;
    }
    // כתיב בריטי תקין שבודק האיות האמריקאי דוחה (centre, colour, organise): לא מתקנים
    static bool British(string w, string us) {
        return w.EndsWith("tre") || w.Contains("our") && us.Replace("or", "our") == w || w.Contains("ise") || w.Contains("isation")
            || w.Contains("yse") || w.EndsWith("ence") && us.EndsWith("ense") || w.Contains("ll") && us == w.Replace("ll", "l") || w.EndsWith("ogue");
    }
    static bool Swapped(string a, string b) {
        if (a.Length != b.Length || a.Length < 2) return false;
        int i = 0; while (i < a.Length && a[i] == b[i]) i++;
        return i + 1 < a.Length && a[i] == b[i + 1] && a[i + 1] == b[i] && a.Substring(i + 2) == b.Substring(i + 2);
    }
    static int EditDist(string a, string b) {
        var d = new int[a.Length + 1, b.Length + 1];
        for (int i = 0; i <= a.Length; i++) d[i, 0] = i;
        for (int j = 0; j <= b.Length; j++) d[0, j] = j;
        for (int i = 1; i <= a.Length; i++)
            for (int j = 1; j <= b.Length; j++) {
                int c = a[i - 1] == b[j - 1] ? 0 : 1;
                d[i, j] = Math.Min(Math.Min(d[i - 1, j] + 1, d[i, j - 1] + 1), d[i - 1, j - 1] + c);
                if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i, j] = Math.Min(d[i, j], d[i - 2, j - 2] + 1);
            }
        return d[a.Length, b.Length];
    }
    static SpellResult EnResult(string fix, bool grammar) {
        var r = new SpellResult(); r.En = true; r.Grammar = grammar; r.Options.Add(fix);
        if (autoFixOn) r.Fix = fix;
        return r;
    }
    static SpellResult EnglishCheck(string w, string prev, string pp, string term) {
        if (!IsLetters(w)) return null;
        // לפני גרש: חלק מקיצור (hadn't = hadn + t). לא מתקנים, חוץ מ-i'm -> I'm
        if (term == "'") return w == "i" ? EnResult("I", false) : null;
        if (prev != null) {
            string part;
            bool afterHave = HaveWords.Contains(prev) || (HaveAdverbs.Contains(prev) && pp != null && HaveWords.Contains(pp));
            if (afterHave && Participle.TryGetValue(w, out part)) return EnResult(part, true);
            // ignore: התיקון בוטל פעם, והביטול נשמר כשתי המילים (המילה הקודמת והנוכחית)
            if (prev == "of" && pp != null && OfModals.Contains(pp) && LooksParticiple(w) && !ignore.Contains(prev + " " + w)) {
                if (!autoFixOn) return null;
                var r = new SpellResult(); r.En = true; r.Grammar = true;
                r.PrevFix = "have"; r.Fix = Participle.TryGetValue(w, out part) ? part : w;
                return r;
            }
            if (((prev == "a" && NeedsAn(w) && !NotAfterArticle.Contains(w)) || (prev == "an" && NeedsA(w))) && !ignore.Contains(prev + " " + w)) {
                var r = new SpellResult(); r.En = true; r.Grammar = true;
                if (autoFixOn) { r.Fix = w; r.PrevFix = prev == "a" ? "an" : "a"; }
                return r;
            }
        }
        string fixd;
        if (EnFixed.TryGetValue(w, out fixd)) return EnResult(fixd, false);
        if (w.Length < 3 || TechWords.Contains(w) || Acronyms.Contains(w) || EnCommon.Contains(w) || Spell.EnOk(w)) return null;
        string repl; var sugg = new List<string>();
        int action = Spell.EnAdvise(w, out repl, sugg);
        if (action == 2 && repl != null && !Rude(repl) && Regex.IsMatch(repl, "^[a-z' ]+$")) return EnResult(repl, false); // Windows: החלפה ודאית
        if (action != 1) return null;
        string sure = SureEnFix(w, sugg);
        bool rude = sugg.Exists(Rude); // אולי התכוונו לקללה: לא מציעים אותה, ולא מתקנים אוטומטית למילה אחרת
        var near = new List<string>();
        foreach (string s in sugg) if (Regex.IsMatch(s, "^[a-z']+$") && !Rude(s) && (Dist1(w, s) || s == sure)) near.Add(s);
        if (near.Count == 0) return null; // אין הצעה קרובה: כנראה שם או מונח, לא מציגים כלום
        var res = new SpellResult(); res.En = true;
        foreach (string s in near) if (res.Options.Count < MaxOptions) res.Options.Add(s);
        if (autoFixOn && !rude) {
            if (sure != null) res.Fix = sure;
            else if (near.Count == 1 && w.Length >= 4 && EnCommon.Contains(near[0]) && !EnCommon.Contains(w) && !British(w, near[0])) res.Fix = near[0];
        }
        return res;
    }
    public static string SimulateEn(string word, string prev, string pp) {
        if (!Spell.Init()) return "NO SPELL";
        var keys = new List<int>();
        foreach (char c in word) keys.Add(CharToVk(c));
        int[] k = keys.ToArray();
        SpellResult sr;
        string r = DecidePlain(KeysToEng(k), KeysToHeb(k), true, LetterCount(k), prev, pp, " ", out sr);
        if (r == null) return "-";
        return sr != null && sr.PrevFix != null ? sr.PrevFix + " " + r : (sr != null ? "spell:" : "") + r;
    }

    // ---------- תיקון כתיב ----------
    // מילה שבודק האיות של Windows דוחה: מייצרים מילים קרובות (טעות אחת), משאירים רק מילים תקינות,
    // ומדרגים לפי שכיחות ולפי סוג הטעות. הכי סבירה מתוקנת אוטומטית, והשאר מוצעות בחלון בתחתית המסך.
    static bool spellOn = true;   // תיקון כתיב פעיל
    static bool autoFixOn = true; // לתקן אוטומטית. כבוי: רק להציע בחלון, בלי לשנות את המילה
    const int MaxOptions = 4;     // הצעות בחלון
    const int KnownFreq = 30;     // מילה ששכיחה לפחות כך ברשימת השכיחות נחשבת תקינה (סלנג, שמות)
    const int MuchMoreCommon = 20; // פי כמה שכיחה צריכה להיות מילה קרובה כדי לתקן מילה מרשימת השכיחות
    const int AutoFreq = 3;       // תיקון אוטומטי רק למילה שמופיעה ברשימת השכיחות לפחות כך
    // אות מיותרת שאינה טעות הקלדה רגילה (Edit.ExtraOther) מתוקנת אוטומטית רק כשהכול מתקיים: מילה ארוכה,
    // שלא מופיעה ברשימת השכיחות, האות באמצע המילה, ויש לה רק אפשרות אחת והיא שכיחה (והנקורדה -> והנקודה)
    const int StrayMinLen = 8;
    const int StrayMinFreq = 100;
    static Dictionary<string, int> freq = new Dictionary<string, int>();

    // סוג הטעות, מהסביר לפחות סביר
    enum Edit { Final, Sound, Adjacent, Sound2, Transpose, Extra, MissingVowel, Missing, ExtraOther }
    class Cand { public string Word; public Edit Kind; public double Score; }
    public class SpellResult {
        public string Fix;        // התיקון האוטומטי, או null
        public string PrevFix;    // תיקון של המילה הקודמת (עם/אם, לא/לו), או null
        public bool Unknown;      // תיקון כתיב (לא לפי הקשר): המילה שהוקלדה לא תקינה, ואפשר להוסיף אותה למילון
        public List<string> Options = new List<string>(); // ההצעות, מהסבירה ביותר
        public bool En, Grammar; // תיקון באנגלית; תיקון דקדוק או הקשר
    }

    static readonly string[] SoundGroups = { "כקח", "תט", "אע", "סש" };
    // דומות בצליל אבל פחות בטוח (עוודה -> עבודה, אחברים -> החברים)
    static readonly string[] SoundGroups2 = { "בו", "אה" };
    const string Finals = "ךםןףץ", NonFinals = "כמנפצ";
    const string Letters = "אבגדהוזחטיכלמנסעפצקרשת";
    static char Base(char c) { int f = Finals.IndexOf(c); return f >= 0 ? NonFinals[f] : c; }
    static bool IsHebLetter(char c) { return c >= 'א' && c <= 'ת'; }
    // אות סופית רק בסוף מילה
    static string FixFinals(string w) {
        var a = w.ToCharArray();
        for (int i = 0; i < a.Length; i++) {
            if (i < a.Length - 1) a[i] = Base(a[i]);
            else { int n = NonFinals.IndexOf(a[i]); if (n >= 0) a[i] = Finals[n]; }
        }
        return new string(a);
    }

    // מקשים סמוכים בפריסה העברית (לפי מיקום המקש במקלדת)
    static readonly Dictionary<char, string> Near = BuildNear();
    static Dictionary<char, string> BuildNear() {
        string[] rows = { "qwertyuiop", "asdfghjkl;", "zxcvbnm,./" };
        var d = new Dictionary<char, string>();
        for (int r = 0; r < 3; r++) for (int i = 0; i < rows[r].Length; i++) {
            char h = EngToHeb(rows[r][i]);
            if (!IsHebLetter(h)) continue;
            var sb = new StringBuilder();
            int[,] around = { { r, i - 1 }, { r, i + 1 }, { r - 1, i }, { r - 1, i + 1 }, { r + 1, i - 1 }, { r + 1, i } };
            for (int j = 0; j < 6; j++) {
                int rr = around[j, 0], ii = around[j, 1];
                if (rr < 0 || rr > 2 || ii < 0 || ii >= rows[rr].Length) continue;
                char n = EngToHeb(rows[rr][ii]);
                if (IsHebLetter(n)) sb.Append(n);
            }
            d[h] = sb.ToString();
        }
        return d;
    }

    static int Freq(string w) {
        int f;
        bool listed = freq.TryGetValue(w, out f);
        if (f < LoanFreq && IsMine(w)) return LoanFreq; // מילה מהמילון שלי: לפחות כמו מילה לועזית
        if (listed) return f;
        return IsLoan(w) ? LoanFreq : 0;
    }

    // מילים לועזיות ושמות מותגים שכיחים, שבודק האיות של Windows לא מכיר, גם עם אותיות שימוש (בווטסאפ, לאינסטגרם).
    // מילה כזו לא מתוקנת, וטעות הקלדה בה מתוקנת אליה (בווטסטפ -> בווטסאפ)
    const string LoanWordsList =
        "וואטסאפ ווטסאפ וואטסאפים וואצאפ ווצאפ אינסטגרם אינסטה טיקטוק טלגרם פייסבוק יוטיוב גוגל ג'ימייל ג'מייל נטפליקס ספוטיפיי טוויטר " +
        "לינקדאין אמזון וויז ווייז מייל מיילים אימייל אימיילים אפליקציה אפליקציות אפליקציית אייפון אנדרואיד סמארטפון " +
        "סטורי סטוריז פוסט פוסטים לייק לייקים אונליין אופליין לינק לינקים סקרינשוט סקרינשוטים אפדייט דדליין פידבק סטטוס " +
        "סלפי טאבלט לפטופ וייפיי וויפי בלוטות' בלוטוס ווצאפים הייטק סטארטאפ צ'אט צ'אטים צ'טג'יפיטי ג'יפיטי מיקרוסופט אאוטלוק אקסל " +
        "פאוורפוינט ווינדוס אנדרואידים קליק דאונלוד אפלוד פודקאסט פודקאסטים בלוג בלוגים פלייליסט " +
        // סלנג של מחשבים ופיתוח (יוזר, בגיט, הריפו)
        "יוזר יוזרים גיט גיטהאב גיטלאב ריפו ריפוזיטורי באג באגים דיבאג דיפלוי קומיט קומיטים ברנץ' מרג' פוש פול ריקווסט " +
        "פרונט פרונטאנד בקאנד בקנד סרבר סרברים דאטה דאטהבייס פייתון ג'אווה ג'אווהסקריפט סקריפט סקריפטים פרומפט פרומפטים " +
        "טוקן טוקנים לוגין לוגאין לוג לוגים דשבורד ספרינט טיקט טיקטים פיצ'ר פיצ'רים אדמין פסוורד ראוטר נוזקה דומיין קלאוד " +
        "קונפיג אפדייטים פאץ' טרמינל לינוקס אובונטו דוקר קוברנטיס וורדפרס " +
        // מילים שמשתמשים ביקשו להוסיף
        "דיגיטל נטפרי קיה " +
        // מילים לועזיות נפוצות שבודק האיות של Windows לא מכיר
        "אנלוג סמארטפונים סמארטווץ' אייפונים אייפד אייפדים איירפודס שיאומי לפטופים טאבלטים ראוטרים סוויצ'ים " +
        "פיירוול אנטיוירוס פישינג פרוקסי קריפטו ביטקוין בלוקצ'יין קאשינג דומיינים הוסטינג סטרימינג סטרימר " +
        "סטרימרים פלייליסטים אקסבוקס גיימינג גיימרים אווטאר אמוג'י אימוג'י האשטאג האשטאגים פולואורס פולואו " +
        "אינפלואנסר אינפלואנסרים טוויטים פינטרסט סנאפצ'ט דיסקורד סקייפ וויקס שופיפיי פייפאל עליאקספרס אליאקספרס " +
        "ג'מיני קופיילוט צ'אטבוט צ'אטבוטים אוטומציות דאשבורד דשבורדים וידג'ט ווידג'ט ווידג'טים פלאגין פלאגינים " +
        "טמפלייט טמפלייטים פופאפ באנדל אילוסטרייטור קאנבה פיגמה פאוורפוינטים דרופבוקס אנדרואידי פרינטר ספיקרים " +
        "פאוורבנק סמארט קונטרולר מיקרוצ'יפ גיגהבייט מגהבייט טרהבייט קלאודפלייר אנסיבל פוסטמן פייתוניסט " +
        "ג'אווהסקריפטים ריאקט אנגולר לאראבל דיבאגינג דיבאגר פריימוורק פריימוורקים אנדפוינט אנדפוינטים דיפלוימנט " +
        "רפקטור רפקטורינג פולסטאק דבאופס סטייג'ינג פרודקשן הוטפיקס רילייס פרילנסרים פרילנסרית סטארטאפים " +
        "סטארטאפיסט אקזיטים מנג'מנט פרויקטור ברנדינג קופירייטרית וובינר וובינרים דדליינים מיטינג מיטינגים " +
        "אונבורדינג קואצ'ינג קואצ'ר מנטורים מנטורינג אנליטיקס אנליטיקה בנצ'מרק קאשבק פרימיום אאוטלט סטאז'ר " +
        "סטאז'רים מקיאטו בראוניז מאפינס קאפקייק קאפקייקס צ'יזקייק צ'יזבורגר נודלס נאצ'וס בוריטו טאקו פיצריה " +
        "סמוד'י קינואה ג'לטו בראנץ' דונאטס דונאט פילאטיס קרוספיט פיטנס טרדמיל קיקבוקס סקייטבורד סקייטבורדים " +
        "קונדישינר מייקאפ דאודורנט סווטשירט סווטשירטים טישרט טרנינגים אאוטפיט אאוטפיטים רילוקיישן לאונג' צ'קאין " +
        "צ'קאאוט בוקינג איירביאנבי קאסטינג סאונדטראק סטנדאפ בייביסיטרית סטרסי קרינג' קרינג'י באלאנס";
    const int LoanFreq = 50; // נמוך: מילה עברית שכיחה קרובה גוברת
    static HashSet<string> loanWords = new HashSet<string>(LoanWordsList.Split(' '));
    const string LoanPrefixes = "ובהלמשכ";
    static bool IsLoan(string w) {
        for (int i = 0; i <= 2 && w.Length - i >= 3; i++) { // עד שתי אותיות שימוש (ובווטסאפ, מהאינסטגרם)
            if (i > 0 && LoanPrefixes.IndexOf(w[i - 1]) < 0) return false;
            if (loanWords.Contains(w.Substring(i))) return true;
        }
        return false;
    }

    // המילון שלי (my-words.txt): מילים שהמשתמש הוסיף. לא מתוקנות, מוצעות כתיקון לטעות הקלדה ומומרות מפריסה אנגלית.
    // בכל שינוי מחליפים את הסט כולו, כי בדיקת האיות קוראת אותו מתהליכון אחר
    static HashSet<string> myWords = new HashSet<string>();
    static bool IsMine(string w) {
        HashSet<string> mine = myWords;
        if (mine.Count == 0) return false;
        if (mine.Contains(w)) return true; // מילה בת 2 אותיות: רק בדיוק כך
        for (int i = 1; i <= 2 && w.Length - i >= 3; i++) { // עד שתי אותיות שימוש, כמו במילים לועזיות
            if (LoanPrefixes.IndexOf(w[i - 1]) < 0) return false;
            if (mine.Contains(w.Substring(i))) return true;
        }
        return false;
    }

    // כתיב עם יי או וו כפולים שבודק האיות של Windows לא מכיר (פרוייקטים, אבל פרויקטים תקין):
    // מקבלים אותו אם הוא נפוץ בשתי רשימות השכיחות, ובלי האות הכפולה הוא מילה תקינה. כך לא מוצעים שמות וסלנג
    const int VariantFreq = 100;
    static HashSet<string> inBothLists = new HashSet<string>();
    static bool CommonVariant(string w) {
        if (!inBothLists.Contains(w) || Freq(w) < VariantFreq) return false;
        for (int i = 1; i < w.Length; i++)
            if (w[i] == w[i - 1] && (w[i] == 'י' || w[i] == 'ו') && Spell.HeOk(w.Remove(i, 1))) return true;
        return false;
    }

    // מקללות מתעלמים: לא משנים מילה כזו, ולא מתקנים, מציעים או ממירים אליה (רשימת השכיחות לקוחה מכתוביות).
    // הרשימה שמורה רק כגיבוב חד-כיווני (FNV-1a של 32 ביט), כדי שלא תופיע בקוד. גם build/clean_words.py קורא אותה מכאן
    // שורשים: גם אחרי עד שלוש אותיות שימוש
    const string RudeStemHashes =
        "0158cba8 0478c8cc 0887675a 09be9b33 0ba49acc 0ca49c5f 10531050 10a1b675 1173924e 12b688db 13439666 1747433c " +
        "1824c047 1b304404 1c532334 1d109e90 1d9ecad2 2212f4e6 2366c4f6 242ef381 25d7378f 27b6a9ea 281b580b 28c35dd3 " +
        "29e0bca7 2bfc8c3a 2c064940 2e9d4381 32d74c06 33f1b2c4 33fc1fb1 34c370b7 35ede4d3 363752a9 37435dbd 390353ff " +
        "393f3ac5 3ac0c46b 3c291253 3cd310d4 3d12683e 422dbd39 42850b17 42a4f161 452dc1f2 48d210ce 4c05e453 4d79f9ed " +
        "4da05dc6 53534ab0 549ef124 57302c3b 5c135034 5facc56a 615e0477 61b792bc 65999721 663f819c 67a45304 6daa1b5d " +
        "6eb005ef 702e05a3 70b52c79 73ef2908 75c9ea19 77b7b55e 78b7b6f1 7a5d99f3 7c8c8419 7f182cdc 7f2672b3 807bd323 " +
        "84af5aa8 85e435f0 8784ff0d 87d78bda 89ba33a7 8c604d04 8f4734a6 9222b659 92341392 9494427b 96a6be44 995a497d " +
        "9adbf0bb 9eb49d2d a1ad3da8 a1efb578 a205a929 a8d210e5 ac4d6e64 af5c0468 b038feb5 b17eabc5 b26d82d7 b9390ce0 " +
        "bb8f5649 be86e9d0 bfa5583d bfde74c0 c41084f2 c545cc59 c61d0fb5 c6492119 c8f6dceb cf0a8dcf d24daa36 d358833e " +
        "d8e628bf d8ffe4f6 dbaea797 dc72e402 dd72e595 df46429a e10aaa25 e4734b77 e76ffefe ec40b045 ef86d9ee f362ab1e " +
        "f5dc34ae f75e1150 f765922b f8c59351 fc0bad0f";
    // מילים שלמות בלבד, כדי לא לפגוע במילים תקינות
    const string RudeExactHashes =
        "0230f95c 06ce90bb 06d6111e 08c0cdc2 093e617e 0b9df3e9 0f50f455 12412f0f 1ae0ddd5 1bf27f71 1d25509a 1ec31bb8 " +
        "1f414386 20300b17 24f25151 258a7caf 261b7fff 277d4e43 2ac69f93 2ce3d489 3272efda 355d6c66 35e5dbdd 37c91463 " +
        "3b062093 3c037bc2 3c4b9815 3d5212ee 3ddddba5 3f0ecdc0 3f4dac77 40d455c0 479da65d 4c83bc1f 4caa46b9 5150b042 " +
        "54540bb3 5539afeb 569c9a5a 56f370f1 5836fe68 589211ca 59c6ac96 5cbc4498 63cfa4ff 6537d094 661cef32 69568c4d " +
        "6cd5e87b 70067402 718d53ba 73d889a4 741750ab 769e7832 76d001dc 77511b3b 7c9ae63f 7daa93dc 81602170 8195f8fd " +
        "81d50653 82e25129 842861e5 880216d5 8814611d 893dcdb6 8bf7e555 8ecabb9d 8feef9d1 9112a2f8 91b887d3 91e43548 " +
        "921470db 92a4ff90 953faea5 955b3ec5 9fb339dc a136c6e4 a4705559 a5f0c0dc a615602a a856eb33 aa803f3d ad53f7b9 " +
        "b57b1864 b99bf986 ba6b72de bc712e58 bcbed259 bfda4f1c c6dbea90 ca4f5564 cda2b38b ce001aba cf5447f4 d128807e " +
        "d13fac65 d22719e7 d2b441ef d4a3b882 d7337605 d81a559f d8a26d36 d95c3b1f da13ae96 dbafbd1d dc82f8cf e0d555d7 " +
        "e1e0ef76 e1e3a87a e6774d4a e8e7a15a f0b431ae f521ea0a";
    static readonly HashSet<uint> rudeStems = HashList(RudeStemHashes), rudeExact = HashList(RudeExactHashes);
    static HashSet<uint> HashList(string list) {
        var d = new HashSet<uint>();
        foreach (string x in list.Split(' ')) d.Add(Convert.ToUInt32(x, 16));
        return d;
    }
    // הגיבוב של w מהמקום start עד הסוף, בלי להקצות מחרוזת. אותיות אנגליות גדולות נחשבות קטנות
    static uint Hash(string w, int start) {
        unchecked {
            uint x = 2166136261;
            for (int i = start; i < w.Length; i++) {
                char c = w[i];
                if (c >= 'A' && c <= 'Z') c = (char)(c + 32);
                x = (x ^ c) * 16777619;
            }
            return x;
        }
    }
    static bool Rude(string w) {
        if (string.IsNullOrEmpty(w)) return false;
        if (rudeExact.Contains(Hash(w, 0))) return true;
        for (int i = 0; i <= 3 && i < w.Length; i++) {
            if (i > 0 && "ובהלשכמ".IndexOf(w[i - 1]) < 0) break;
            if (rudeStems.Contains(Hash(w, i))) return true;
        }
        return false;
    }
    // קללה בעברית שהמשתמש לא הוסיף למילון שלו, גם אם הוקלדה בלי אות סופית
    static bool RudeHeb(string heb) { return (Rude(heb) || Rude(FixFinals(heb))) && !IsMine(heb); }
    // מה שהוקלד הוא קללה באחת הפריסות (באנגלית ; , . בסוף המילה הם גם פיסוק): משאירים כמו שהוא
    static bool SkipRude(string eng, string heb) { return Rude(eng.TrimEnd(';', ',', '.')) || RudeHeb(heb); }

    // כל המילים התקינות במרחק טעות אחת
    static List<Cand> Candidates(string w) {
        var seen = new HashSet<string> { w };
        var list = new List<Cand>();
        bool haveFreq = freq.Count > 0;
        Action<string, Edit> add = (n, kind) => {
            if (!IsLoan(n) && !IsMine(n)) n = FixFinals(n); // לועזית נכתבת לפעמים בלי אות סופית (וואטסאפ). מילה מהמילון שלי: כמו שנשמרה
            if (n.Length < 2 || !seen.Add(n) || ignore.Contains(n)) return;
            // טעויות שמייצרות הרבה מועמדים: רק מילים מרשימת השכיחות (מהיר, ופחות מילים נדירות)
            if (kind > Edit.Sound && haveFreq && Freq(n) == 0) return;
            bool mine = IsMine(n); // מה שהמשתמש הוסיף בעצמו מוצע גם אם הוא קללה
            if (!(mine || Spell.HeOk(n) || CommonVariant(n) || IsLoan(n)) || (!mine && Rude(n))) return; // מילון Windows: שמות וסלנג מרשימת השכיחות לא מוצעים
            list.Add(new Cand { Word = n, Kind = kind });
        };
        add(w, Edit.Final); // אות סופית באמצע מילה, או רגילה בסוף
        // מילה מהמילון שלי שנשמרה בלי אות סופית, והוקלדה עם אות סופית
        string open = w.Substring(0, w.Length - 1) + Base(w[w.Length - 1]);
        if (IsMine(open)) add(open, Edit.Final);
        for (int i = 0; i < w.Length; i++) {
            char c = Base(w[i]);
            foreach (string g in SoundGroups) {
                if (g.IndexOf(c) < 0) continue;
                foreach (char b in g) if (b != c) add(w.Substring(0, i) + b + w.Substring(i + 1), Edit.Sound);
            }
        }
        for (int i = 0; i < w.Length; i++) {
            char c = Base(w[i]);
            foreach (string g in SoundGroups2) {
                if (g.IndexOf(c) < 0) continue;
                foreach (char b in g) if (b != c) add(w.Substring(0, i) + b + w.Substring(i + 1), Edit.Sound2);
            }
        }
        for (int i = 0; i < w.Length; i++) {
            string near;
            if (Near.TryGetValue(w[i], out near)) foreach (char b in near) add(w.Substring(0, i) + b + w.Substring(i + 1), Edit.Adjacent);
        }
        for (int i = 0; i + 1 < w.Length; i++)
            if (w[i] != w[i + 1]) add(w.Substring(0, i) + w[i + 1] + w[i] + w.Substring(i + 2), Edit.Transpose);
        // אות מיותרת: כפולה, ו/י, או מקש סמוך לשכנה שלה = טעות הקלדה רגילה. אחרת (רזין, קרקוב) זה כנראה שם: רק הצעה, חוץ מ-loneStray ב-SpellCheck
        for (int i = 0; i < w.Length; i++) {
            char x = w[i]; string nx;
            bool typo = x == 'ו' || x == 'י' || (i > 0 && w[i - 1] == x) || (i + 1 < w.Length && w[i + 1] == x) ||
                (Near.TryGetValue(x, out nx) && ((i > 0 && nx.IndexOf(w[i - 1]) >= 0) || (i + 1 < w.Length && nx.IndexOf(w[i + 1]) >= 0)));
            add(w.Remove(i, 1), typo ? Edit.Extra : Edit.ExtraOther);
        }
        for (int i = 0; i <= w.Length; i++)
            foreach (char b in Letters) add(w.Insert(i, b.ToString()), b == 'ו' || b == 'י' ? Edit.MissingVowel : Edit.Missing);
        return list;
    }

    // ---------- דירוג ----------
    // שכיחות המילה + סוג הטעות + כמה היא מתאימה אחרי המילה הקודמת (צמדי מילים)
    static double Score(Cand c, string prev) {
        return Math.Log(Freq(c.Word) + 1) + EditBonus(c.Kind) + PairBonus(prev, c.Word);
    }
    // 1% מהפעמים שהמילה הקודמת מופיעה, באה אחריה המילה הזו: בערך 2.4. צמד שלא נמצא: 0
    static double PairBonus(string prev, string w) {
        if (prev == null) return 0;
        double share = PairCount(prev, w) / PairTotal(prev);
        return share > 0 ? Math.Log(1 + 1000 * share) : 0;
    }
    static double EditBonus(Edit k) {
        switch (k) {
            case Edit.Final: return 4;
            case Edit.Sound: return 2.5;
            case Edit.Adjacent: return 2;
            case Edit.Sound2: return 2;
            case Edit.Transpose: return 1.5;
            case Edit.MissingVowel: return 1.5;
            case Edit.Extra: return 1;
        }
        return 0.5;
    }

    // טעויות נפוצות שבודק האיות של Windows מקבל כמילה תקינה, או שיש להן כמה מילים קרובות (פשפוש, מתעקב), וגם מילים בנות 2 אותיות (לע). רק מילים שאינן קיימות בעברית
    static readonly Dictionary<string, string> KnownTypos = new Dictionary<string, string> {
        { "שחכתי", "שכחתי" }, { "שחכת", "שכחת" }, { "שחכנו", "שכחנו" }, { "שחכתם", "שכחתם" }, { "שחכה", "שכחה" }, { "שחכו", "שכחו" },
        { "עיקוב", "עיכוב" }, { "העיקוב", "העיכוב" }, { "בעיקוב", "בעיכוב" }, { "לעיקוב", "לעיכוב" }, { "מהעיקוב", "מהעיכוב" }, { "עיקובים", "עיכובים" },
        { "פשפוס", "פספוס" }, { "הפשפוס", "הפספוס" }, { "פשפוסים", "פספוסים" },
        // לע במקום לא, אצ במקום את (צ ליד ת; צ לא סופית בסוף מילה איננה מילה), כגדי במקום כדי (ג ליד ד; בודק האיות מקבל כ+גדי), חא במקום לא (ח ליד ל), ומשפחות של טעויות נפוצות (מתעקב, הפנתי, להינות, אפליקצית)
        { "לע", "לא" }, { "אצ", "את" }, { "ולע", "ולא" }, { "שלע", "שלא" }, { "כשלע", "כשלא" }, { "כגדי", "כדי" }, { "וכגדי", "וכדי" },
        { "חא", "לא" }, { "וחא", "ולא" }, { "שחא", "שלא" }, { "כשחא", "כשלא" },
        { "מתעקב", "מתעכב" }, { "מתעקבת", "מתעכבת" }, { "מתעקבים", "מתעכבים" }, { "שמתעקבת", "שמתעכבת" }, { "אתעקב", "אתעכב" },
        { "שאתעקב", "שאתעכב" }, { "תתעקב", "תתעכב" }, { "שתתעקב", "שתתעכב" }, { "להתעקב", "להתעכב" }, { "התעקבתי", "התעכבתי" },
        { "הפנתי", "הפניתי" }, { "שהפנתי", "שהפניתי" }, { "הפנתם", "הפניתם" }, { "להינות", "ליהנות" },
        { "אפליקצית", "אפליקציית" }, { "באפליקצית", "באפליקציית" }, { "לאפליקצית", "לאפליקציית" }
    };

    // ---------- שתי מילים שנדבקו (ביןמילים -> בין מילים) ----------
    const int SplitMinFreq = 100;     // כל אחת משתי המילים שכיחה לפחות כך ברשימת השכיחות
    const int SplitCommonFreq = 1000; // אחרי אות סופית ובלי מילה קרובה: שתי מילים שכיחות כאלה מספיקות גם בלי צמד
    const int SplitAutoPair = 1000;   // צמד שכיח כזה: מפצלים אוטומטית
    const int SplitSuggestPair = 100; // צמד כזה: הצעה בחלון (אחרי אות סופית מספיק כל צמד; במילה ארוכה ראו SplitLongLen)
    const int SplitMinLen = 6;        // בלי אות סופית באמצע: מפצלים אוטומטית רק מילה ארוכה
    const int SplitLongLen = 8;       // ממילה באורך כזה גם צמד של SplitSuggestPair מפוצל אוטומטית, אם אין פיצול אחר עם צמד מוכר
    const int SplitWholeFreq = 5000;  // מילה אחת שכיחה כזו, שחסר בה רק תיקון של אות סופית, גוברת על הפיצול (כנראה)
    class SplitCand { public string Text; public double Pairs, Freqs; public bool Final, BothCommon, Only; } // Only = זה הפיצול היחיד שהצמד שלו מוכר
    // טעות כתיב נפוצה במילה אחת (מישהוא, כלשהוא), ולא שתי מילים (מי שהוא, כל שהוא)
    static readonly HashSet<string> NoSplit = new HashSet<string>("מישהוא מישהיא כלשהוא כלשהיא איזשהוא איזשהיא משהוא".Split(' '));
    static bool IsNoSplit(string w) {
        for (int i = 0; i + 5 <= w.Length; i++) {
            if (NoSplit.Contains(w.Substring(i))) return true;
            if (LoanPrefixes.IndexOf(w[i]) < 0) break;
        }
        return false;
    }
    // הבדיקות הזולות לחצי: אות סופית רק בסוף (מלבד לועזית ומהמילון שלי), לא קללה ולא ברשימת ההתעלמות
    static bool SplitHalf(string h) { return (FixFinals(h) == h || IsLoan(h) || IsMine(h)) && !RudeHeb(h) && !ignore.Contains(h); }
    static bool SplitValid(string h) { return IsLoan(h) || IsMine(h) || Spell.HeOk(h); }
    // הפיצול הסביר ביותר לשתי מילים (לפי הצמד, ואז לפי השכיחויות), או null
    static SplitCand SplitWord(string w) {
        if (Freq(w) >= KnownFreq || IsNoSplit(w)) return null; // שמות וסלנג (אלאדין, עבדאללה) לא מפצלים
        SplitCand best = null;
        int known = 0; // כמה פיצולים תקינים עם צמד מוכר
        for (int i = 2; i <= w.Length - 2; i++) {
            string a = w.Substring(0, i), b = w.Substring(i), both = a + " " + b;
            int fa = Freq(a), fb = Freq(b);
            if (fa < SplitMinFreq || fb < SplitMinFreq || !SplitHalf(a) || !SplitHalf(b) || ignore.Contains(both)) continue;
            double pairs = PairCount(a, b), freqs = (double)fa * fb;
            bool worse = best != null && (pairs < best.Pairs || (pairs == best.Pairs && freqs <= best.Freqs));
            if (worse && pairs == 0) continue;
            if (!SplitValid(a) || !SplitValid(b)) continue; // בודק האיות אחרון (יקר)
            if (pairs > 0) known++;
            if (worse) continue;
            best = new SplitCand { Text = both, Pairs = pairs, Freqs = freqs, Final = Finals.IndexOf(a[i - 1]) >= 0,
                BothCommon = fa >= SplitCommonFreq && fb >= SplitCommonFreq };
        }
        if (best != null) best.Only = known == 1;
        return best;
    }

    static SpellResult SpellCheck(string w, string prev, string pp, string term) {
        if (ignore.Contains(w) || RudeHeb(w)) return null;
        foreach (char c in w) if (!IsHebLetter(c)) return null;
        SpellResult ctx = ContextFix(prev, pp, w, term);
        // לפי הקשר לא משנים מילה מהמילון שלי: לא את הנוכחית, ולא את הקודמת
        if (ctx != null && !IsMine(ctx.PrevFix != null ? prev : w)) { ctx.Grammar = true; return ctx; }
        if (IsMine(w)) return null; // לפני KnownTypos: מה שהמשתמש הוסיף גובר
        string known;
        // שתי אותיות ואז גרשיים: תחילת ראשי תיבות (אצ"ל), לא שגיאה
        if (KnownTypos.TryGetValue(w, out known) && !(w.Length == 2 && term == "\"")) {
            var k = new SpellResult(); k.Unknown = true; k.Options.Add(known);
            if (autoFixOn) k.Fix = known;
            return k;
        }
        if (w.Length < 3) return null;
        for (int i = 2; i < w.Length; i++) if (w[i] == w[i - 1] && w[i] == w[i - 2]) return null; // חחח, ההה
        if (Spell.HeOk(w) || IsLoan(w)) return null;
        List<Cand> cands = Candidates(w);
        // מילה שבודק האיות דוחה אבל מופיעה ברשימת השכיחות (סלנג, שמות, וגם טעויות נפוצות כמו שחכתי):
        // מתקנים רק אם יש מילה קרובה שכיחה בהרבה (שכחתי)
        int fw = Freq(w);
        if (fw >= KnownFreq) cands.RemoveAll(c => Freq(c.Word) < (long)fw * MuchMoreCommon);
        // שתי מילים שנדבקו. sure = בטוחים מספיק לתיקון אוטומטי; אחרת אולי רק הצעה
        SplitCand split = SplitWord(w);
        // כשמספיק לתקן אות סופית כדי לקבל מילה אחת נפוצה (כןראה -> כנראה), זו הטעות הסבירה ולא רווח חסר
        bool splitSure = split != null && !cands.Exists(c => c.Kind == Edit.Final && Freq(c.Word) >= SplitWholeFreq) && (split.Final
            ? split.Pairs >= SplitAutoPair || (cands.Count == 0 && (split.Pairs > 0 || split.BothCommon))
            : cands.Count == 0 && w.Length >= SplitMinLen && (split.Pairs >= SplitAutoPair
                || (w.Length >= SplitLongLen && split.Pairs >= SplitSuggestPair && split.Only)));
        if (split != null && !splitSure && split.Pairs < SplitSuggestPair && !(split.Final && split.Pairs > 0)) split = null;
        if (cands.Count == 0 && split == null) return null;
        foreach (Cand c in cands) c.Score = Score(c, prev);
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        var r = new SpellResult(); r.Unknown = true;
        for (int i = 0; i < cands.Count && i < MaxOptions; i++) r.Options.Add(cands[i].Word);
        // מילה שבאה אחרי תואר (משפחת, מר, הרב) היא כנראה שם: לא משנים אותה
        string pv0;
        bool named = prev != null && NameTitles.Contains(NoVav(prev, out pv0));
        if (splitSure && autoFixOn && !named) {
            AddSplit(r, split.Text, 0);
            r.Fix = split.Text;
            return r;
        }
        if (cands.Count == 0) { AddSplit(r, split.Text, 0); return r; }
        Cand top = cands[0];
        // בטוחים מספיק: המילה שכיחה, או שיש רק אפשרות אחת והיא אות סופית או אות שנשמעת אותו דבר
        bool sure = (freq.Count > 0 && Freq(top.Word) >= AutoFreq) || (cands.Count == 1 && top.Kind <= Edit.Sound);
        // תיקון אוטומטי רק כשהמילה המובילה עדיפה בבירור על השנייה. אחרת רק הצעה בחלון
        if (cands.Count > 1 && top.Score - cands[1].Score < NeedMargin(top.Kind, cands[1].Kind)) sure = false;
        bool loneStray = cands.Count == 1 && w.Length >= StrayMinLen && fw == 0 && Freq(top.Word) >= StrayMinFreq &&
            top.Word != w.Substring(1) && top.Word != FixFinals(w.Substring(0, w.Length - 1)); // בהתחלה ובסוף זו כנראה אות שימוש או נטייה (דובדבנית)
        if ((top.Kind == Edit.ExtraOther && !loneStray) || named) sure = false;
        if (sure && autoFixOn) r.Fix = top.Word;
        // יש תיקון אוטומטי למילה אחת: הוא נשאר, והפיצול רק עוד הצעה כשהצמד שכיח
        if (split != null && (r.Fix == null || split.Pairs >= SplitAutoPair))
            AddSplit(r, split.Text, r.Fix == null && split.Final && split.Pairs >= SplitSuggestPair ? 0 : r.Options.Count);
        return r;
    }
    // מוסיף את הפיצול להצעות במקום at, כך שלא ייחתך כשיש כבר MaxOptions הצעות
    static void AddSplit(SpellResult r, string text, int at) {
        r.Options.Insert(Math.Min(at, MaxOptions - 1), text);
        if (r.Options.Count > MaxOptions) r.Options.RemoveAt(MaxOptions);
    }

    // כמה המילה המובילה צריכה לעלות על השנייה בציון (בערך log של יחס הסבירות) כדי לתקן אוטומטית.
    // כשהשנייה נובעת מטעות לא סבירה היא מתחרה חלשה, ומספיק יתרון קטן יותר
    static double NeedMargin(Edit top, Edit second) {
        bool soundOrSwap = top == Edit.Sound || top == Edit.Transpose;
        if (second == Edit.ExtraOther) { // מתחרה חלשה: מילה כזו לא מתוקנת אוטומטית כשיש עוד אפשרות
            if (soundOrSwap) return 0;
            if (top == Edit.MissingVowel) return 0.3;
            if (top == Edit.Missing) return 1;
        }
        if (second == Edit.Extra && soundOrSwap) return 0;
        if (top == Edit.Sound && second == Edit.Adjacent) return 0.3;
        switch (top) {
            case Edit.Final: return 0;
            case Edit.Sound: case Edit.Adjacent: case Edit.Extra: return 0.5;
            case Edit.Missing: return 2;
        }
        return 1;
    }
    static readonly HashSet<string> NameTitles = new HashSet<string>((
        "משפחת למשפחת ממשפחת מר למר גברת לגברת הגברת גב אדון האדון הרב לרב הרבנית רבי דוקטור הדוקטור פרופסור " +
        "השחקן השחקנית הזמר הזמרת הסופר הסופרת שמו שמה קוראים").Split(' '));

    // ---------- עם / אם ----------
    // שתי המילים תקינות, ולכן רק צירופים ברורים. ו בתחילת המילה נשמרת (ואם כן, ועם זאת)
    // המילה הנוכחית לפי הקודמת: "ביחד אם" -> "ביחד עם"
    static readonly Dictionary<string, string> CurRules = new Dictionary<string, string> {
        { "ביחד|אם", "עם" }, { "יחד|אם", "עם" }, { "בשיתוף|אם", "עם" }, { "להתמודד|אם", "עם" },
        { "אודה|עם", "אם" }, { "אשמח|עם", "אם" }, { "נשמח|עם", "אם" } // אודה לך עם תוכלי: "לך" באמצע, ראה AskPhrases
    };
    // המילה הקודמת לפי הנוכחית: "עם כן" -> "אם כן". "אם זאת" רק לפני פסיק ("עם זאת," אבל "אם זאת האמת")
    static readonly Dictionary<string, string> PrevRules = new Dictionary<string, string> {
        { "עם|כן", "אם" }, { "עם|כי", "אם" }, { "עם|ככה", "אם" }, { "אם|זאת,", "עם" }
    };
    // "עם" לפני כינוי גוף (עם הוא יבוא) היא כמעט תמיד "אם"
    static readonly HashSet<string> IfBefore = new HashSet<string>(("הוא היא הם הן אתה את אני אנחנו אתם אתן יש אין").Split(' '));
    // אחרי פועל של בדיקה: גם "עם זה" (תבדוק עם זה עובד)
    static readonly HashSet<string> AskVerbs = new HashSet<string>((
        "תבדוק תבדקי תבדקו לבדוק בדקתי בודק בודקת תברר תבררי לברר בירר ביררתי מעניין שואל שואלת לשאול תשאל תשאלי").Split(' '));
    // שתי מילים שאחריהן "עם" היא "אם" (תגיד לי עם המייל נשלח)
    static readonly HashSet<string> AskPhrases = new HashSet<string> {
        "תגיד לי", "תגידי לי", "תגידו לי", "תודיע לי", "תודיעי לי", "שאלתי אותו", "שאלתי אותה", "שאלתי אותם",
        "שואל אותך", "לי מושג", "לו מושג", "לא ברור", "לא בטוח", "לא בטוחה", "תבדוק בבקשה",
        "אודה לך", "אודה לכם", "אודה לכן", "אשמח מאוד", "נשמח מאוד"
    };
    static readonly Dictionary<string, string> OkevFix = new Dictionary<string, string> {
        { "עוכב", "עוקב" }, { "עוכבת", "עוקבת" }, { "עוכבים", "עוקבים" }, { "עוכבות", "עוקבות" }
    };
    static string NoVav(string w, out string vav) {
        vav = w.Length > 2 && w[0] == 'ו' ? "ו" : "";
        return w.Substring(vav.Length);
    }
    static SpellResult ContextFix(string prev, string pp, string cur, string term) {
        if (prev == null || ignore.Contains(prev + " " + cur)) return null;
        string pv, cv, rep;
        string p = NoVav(prev, out pv), c = NoVav(cur, out cv);
        if ((c == "אם" || c == "עם") && CurRules.TryGetValue(p + "|" + c, out rep)) {
            var r = new SpellResult(); r.Options.Add(cv + rep);
            if (autoFixOn) r.Fix = cv + rep;
            return r;
        }
        string ppv, ppn = pp == null ? null : NoVav(pp, out ppv);
        if (c == "עם" && ppn != null && AskPhrases.Contains(ppn + " " + p)) {
            var r = new SpellResult(); r.Options.Add(cv + "אם");
            if (autoFixOn) r.Fix = cv + "אם";
            return r;
        }
        if (p == "עם" && autoFixOn && !ignore.Contains(prev + " " + cur) &&
            (IfBefore.Contains(cur) || (cur == "זה" && ppn != null && AskVerbs.Contains(ppn)))) {
            var r = new SpellResult(); r.Fix = cur; r.PrevFix = pv + "אם";
            return r;
        }
        // "עוכב אחריך" -> "עוקב אחריך" (שתי המילים תקינות, אבל עיכוב לא בא לפני "אחרי")
        if (autoFixOn && cur.StartsWith("אחרי") && OkevFix.TryGetValue(p, out rep)) {
            var r = new SpellResult(); r.Fix = cur; r.PrevFix = pv + rep;
            return r;
        }
        if ((p == "אם" || p == "עם") && autoFixOn &&
            (PrevRules.TryGetValue(p + "|" + cur, out rep) || (term == "," && PrevRules.TryGetValue(p + "|" + cur + ",", out rep)))) {
            var r = new SpellResult(); r.Fix = cur; r.PrevFix = pv + rep;
            return r;
        }
        // לפי צמדי המילים: המילה הקודמת היא אחת מהמילים שקל להחליף (עם/אם, לא/לו, כל/קל...),
        // ועכשיו רואים גם מה בא אחריה ("יודע אם" אבל "יודע עם מי", "אם חיים לו יגיע" -> "לא יגיע")
        List<string> alts;
        // מדברים על המילים עצמן: "אם ועם", "לא ולו", "עם או אם". לא נוגעים (אחרת יוצא "עם ועם")
        if (Confused.TryGetValue(p, out alts) && (c == p || alts.Contains(c) || cur == "או")) return null;
        if (Confused.TryGetValue(prev, out alts) && autoFixOn && cur != "זאת" && !KeepBefore.Contains(p + " " + cur)) {
            // כמה אפשרויות (את: עת או תא): מבין אלה שמכריעות, זו שהכי נפוצה לפני המילה הבאה
            string best = null;
            foreach (string op in alts)
                if (PairsDecide(pp, prev, op, cur) && (best == null || PairCount(op, cur) > PairCount(best, cur))) best = op;
            // גם המילה הנוכחית מתחלפת (אין לא זמן): אם המילה הקודמת כמו שהיא מתאימה לאפשרות השנייה שלה (אין לו),
            // לא משנים את הקודמת. המילה הבאה תכריע לגבי הנוכחית
            List<string> curAlts;
            if (best != null && Confused.TryGetValue(cur, out curAlts) && PairTotal(prev) > 0 && PairTotal(best) > 0) {
                double keep = PairCount(best, cur) / PairTotal(best);
                foreach (string a in curAlts) {
                    double fit = PairCount(prev, a) / PairTotal(prev);
                    if (fit >= 0.01 && 8 * fit >= keep) { best = null; break; } // "אין לו" צירוף נפוץ, "לו יוכל" לא
                }
            }
            if (best != null) {
                var r = new SpellResult(); r.Fix = cur; r.PrevFix = best;
                return r;
            }
        }
        // המילה הנוכחית היא אחת מהן והמילה הקודמת מתאימה הרבה יותר לאפשרות השנייה: רק הצעה בחלון,
        // כי המילה הבאה עוד יכולה לשנות את התמונה. אם היא תכריע, התיקון יקרה כשהיא תוקלד
        if (Confused.TryGetValue(cur, out alts)) {
            string best = null;
            foreach (string op in alts)
                if (PairCount(prev, op) >= SuggestRatio * Math.Max(PairCount(prev, cur), PairMissing) &&
                    (best == null || PairCount(prev, op) > PairCount(prev, best))) best = op;
            if (best != null) {
                var r = new SpellResult(); r.Options.Add(best);
                return r;
            }
        }
        return null;
    }
    // צירופים נכונים שהסטטיסטיקה טועה בהם: "לו היה" (אילו היה) ו"לא מעט"
    static readonly HashSet<string> KeepBefore = new HashSet<string> {
        "לו היה", "לו היו", "לו היתה", "לו הייתה", "לו הייתי", "לו היית", "לו היינו", "לו הייתם", "לא מעט"
    };
    // מילים תקינות שקל להחליף ביניהן בהקלדה, בזוגות. לכל אחת יש ב-he-pairs.txt.gz את כל הצירופים
    // (אותה רשימה כמו CONFUSED_PAIRS ב-build/make-pairs.py). מלבד עם/אם ולא/לו: אותיות שנשמעות אותו דבר,
    // ושתי אותיות סמוכות שהתחלפו. כל הזוגות עברו בדיקה על צירופים אמיתיים בלי כמעט תיקונים שגויים.
    // מילה יכולה להופיע בכמה זוגות (את: עת, תא)
    const string ConfusedPairs = "אם עם לא לו ולא ולו " +
        "את עת כל קל אין עין כך כח אשר עשר העם האם עליו אליו עליה אליה עלינו אלינו עליהם אליהם עלי אלי " +
        "ראה רעה כבר חבר חיים קיים עשה אשה הכל החל אלו עלו שבת שבט לכם לחם אור עור שאר שער מעלה מאלה להביא להביע שבא שבע " +
        // שתי אותיות סמוכות שהתחלפו (תא הדלת -> את הדלת)
        "את תא אני אין מה הם שלך שכל יכול יוכל כאן אכן שאני שאין למה להם מי ים חושב חשוב כמה מכה אותה ואתה " +
        "ואני ואין עוד ועד שלא שאל אתם אמת אותם ואתם שוב שבו בוא באו שום שמו שלום לשום שהם השם שהם שמה מדי מיד " +
        "שנים נשים די יד שלהם שלמה לשם שלם עבור עברו עבור עובר בית בתי ואת אות ילד ליד לכל כלל ללא לאל בא אב " +
        "זוכר זכור שנה שהן אוי ואי מהם ממה קשר שקר אליו אילו רב בר מכל מלך שאם אשם בהם במה ישר שיר עובדת עבודת " +
        "שמי שים מוות מותו עבד בעד המלך מהלך השנים הנשים שומר שמור שגם גשם שינה שניה מאות אמות חומר חמור מאה אמה האב אהב " +
        "מכות כמות אתו אות";
    static readonly Dictionary<string, List<string>> Confused = BuildConfused();
    static Dictionary<string, List<string>> BuildConfused() {
        var d = new Dictionary<string, List<string>>();
        string[] w = ConfusedPairs.Split(' ');
        Action<string, string> add = (a, b) => {
            List<string> l;
            if (!d.TryGetValue(a, out l)) { l = new List<string>(); d[a] = l; }
            if (!l.Contains(b)) l.Add(b);
        };
        for (int i = 0; i + 1 < w.Length; i += 2) { add(w[i], w[i + 1]); add(w[i + 1], w[i]); }
        return d;
    }

    // ---------- צמדי מילים (he-pairs.txt.gz, מתוך Google Books) ----------
    // כמה פעמים מילה באה אחרי מילה בספרים בעברית. נטען פעם אחת בהפעלה, רק לקריאה
    const double PairMissing = 20;     // צמד שלא ברשימה (הנתונים כוללים רק צמדים שנראו לפחות 40 פעם)
    const double DecideRatio = 64;     // תיקון אוטומטי (עם/אם, לא/לו) רק אם האפשרות השנייה סבירה לפחות פי כך
    const double DecideRatioNoBefore = 24; // כשלמילה שלפני אין נתונים עם אף אחת מהאפשרויות (PairsDecide)
    const double SuggestRatio = 8;     // הצעה בחלון אם האפשרות השנייה שכיחה לפחות פי כך אחרי המילה הקודמת
    static Dictionary<string, int> pairIds = new Dictionary<string, int>();
    static long[] pairTotals = new long[0];    // לכל מילה: כמה פעמים באה אחריה מילה עברית
    static double[] pairInto = new double[0];  // לכל מילה: כמה פעמים באה אחרי מילה אחרת (סכום הצמדים ברשימה)
    static double pairIntoAll;
    static long[] pairKeys = new long[0];      // מזהה ראשונה * 2^32 + מזהה שנייה, ממוין
    static byte[] pairQ = new byte[0];         // 2*log2(מספר הפעמים)

    static int PairId(string w) { int id; return w != null && pairIds.TryGetValue(w, out id) ? id : -1; }
    static double PairTotal(string w) { int id = PairId(w); return id < 0 ? 0 : pairTotals[id]; }
    static double PairCount(string a, string b) {
        int ia = PairId(a), ib = PairId(b);
        if (ia < 0 || ib < 0) return 0;
        int i = Array.BinarySearch(pairKeys, ((long)ia << 32) | (uint)ib);
        return i < 0 ? 0 : Math.Pow(2, pairQ[i] / 2.0);
    }
    // x = מה שהוקלד, y = האפשרות השנייה. משווים: (המילה שלפני, x) ו-(x, המילה שאחרי) מול אותו דבר עם y.
    // מכריעים רק כשהצמד עם המילה שאחרי באמת קיים, וכשהפער גדול מאוד
    static bool PairsDecide(string before, string x, string y, string after) {
        double ya = PairCount(y, after);
        if (ya == 0 || PairTotal(x) == 0 || PairTotal(y) == 0) return false;
        double sx = Math.Max(PairCount(x, after), PairMissing) / PairTotal(x);
        double sy = ya / PairTotal(y);
        bool noBefore = false;
        if (PairTotal(before) > 0) {
            noBefore = (x == "לא" || y == "לא") && PairCount(before, x) == 0 && PairCount(before, y) == 0; // רק לא/לו/לה (אלו/עלו נפגע)
            sx *= Math.Max(PairCount(before, x), PairMissing);
            sy *= Math.Max(PairCount(before, y), PairMissing);
        }
        // המילה שלפני מוכרת אבל לא מופיעה בספרים עם אף אחת מהאפשרויות (לקחנו לא/לו): רק המילה שאחרי מכריעה, ברף נמוך יותר
        return sy >= (noBefore ? DecideRatioNoBefore : DecideRatio) * sx;
    }
    public static void LoadPairs(string path) {
        if (!File.Exists(path)) return;
        var ids = new Dictionary<string, int>();
        var totals = new List<long>(); var keys = new List<long>(); var qs = new List<byte>();
        Func<string, int> id = w => {
            int n;
            if (!ids.TryGetValue(w, out n)) { n = ids.Count; ids[w] = n; totals.Add(0); }
            return n;
        };
        using (var gz = new GZipStream(File.OpenRead(path), CompressionMode.Decompress))
        using (var rd = new StreamReader(gz, Encoding.UTF8)) {
            string line;
            while ((line = rd.ReadLine()) != null) {
                if (line.Length == 0 || line[0] == '#') continue;
                string[] f = line.Split('\t');
                if (f.Length < 3) continue;
                int a = id(f[0]);
                totals[a] = long.Parse(f[1]);
                string[] nx = f[2].Split(' ');
                for (int i = 0; i + 1 < nx.Length; i += 2) {
                    keys.Add(((long)a << 32) | (uint)id(nx[i]));
                    qs.Add(byte.Parse(nx[i + 1]));
                }
            }
        }
        long[] k = keys.ToArray(); byte[] q = qs.ToArray();
        var into = new double[ids.Count]; double intoAll = 0;
        for (int i = 0; i < k.Length; i++) { double c = Math.Pow(2, q[i] / 2.0); into[(int)(uint)k[i]] += c; intoAll += c; }
        Array.Sort(k, q);
        // קודם המערכים ואז המילון: עד שהמילון מוחלף, החיפוש לא מוצא כלום (בטוח מכל תהליכון)
        pairTotals = totals.ToArray(); pairInto = into; pairIntoAll = intoAll; pairKeys = k; pairQ = q; pairIds = ids;
    }

    // שתי רשימות שכיחות: he-freq.txt (כתוביות, ספירות) ו-he-freq-aosp.txt מאותה תיקייה
    // (מקלדת אנדרואיד המקורית, טקסט כתוב, ציון 0-255 בסקאלה לוגריתמית).
    // הציון של אנדרואיד מומר לספירה משוערת לפי המילים שבשתי הרשימות, ולכל מילה נשמר הגבוה מבין השניים
    const double AospBase = 2.861, AospSlope = 0.0358; // log(ספירה) = AospBase + AospSlope * ציון
    public static void LoadFreq(string path) {
        var d = new Dictionary<string, int>();
        var both = new HashSet<string>();
        ReadFreq(path, d, false, null);
        ReadFreq(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(path)), "he-freq-aosp.txt"), d, true, both);
        freq = d; inBothLists = both;
    }
    static void ReadFreq(string path, Dictionary<string, int> d, bool aosp, HashSet<string> both) {
        if (!File.Exists(path)) return;
        foreach (string line in File.ReadAllLines(path, Encoding.UTF8)) {
            if (line.Length == 0 || line[0] == '#') continue;
            int sp = line.IndexOf(' '); int n, old;
            if (sp <= 0 || !int.TryParse(line.Substring(sp + 1), out n)) continue;
            if (aosp) n = (int)Math.Round(Math.Exp(AospBase + AospSlope * n));
            string w = line.Substring(0, sp);
            bool had = d.TryGetValue(w, out old);
            if (had && both != null) both.Add(w); // גם בכתוביות וגם באנדרואיד
            if (!had || n > old) d[w] = n;
        }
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
        if (SkipRude(eng, heb)) return null;
        int letters = LetterCount(keys);
        if (kind == 1) {
            // ראשי תיבות באנגלית (NASA, HTML, AI) נשארים. בודק האיות מאשר כל מילה באותיות גדולות,
            // ולכן בודקים גם את הצורה Nasa (רק מ-3 אותיות: בצורה הזו הוא מקבל כמעט כל צמד אותיות), וגם רשימה קבועה
            if (letters < minLetters || EnValid(eng) || Acronyms.Contains(eng)) return null;
            if (eng.Length > 2 && IsLetters(eng) && Spell.EnOk(char.ToUpperInvariant(eng[0]) + eng.Substring(1))) return null;
            if (IsMine(heb) || Spell.HeOk(heb)) return heb;
        } else if (kind == 2 && engLayout) {
            return char.ToUpperInvariant(eng[0]) + eng.Substring(1);
        } else if (kind == 4) {
            if (letters < minLetters || HasAcronym(keys)) return null;
            if (engLayout) {
                if (EnValid(eng)) return eng;            // helLO -> hello
                if (IsMine(heb) || Spell.HeOk(heb)) return heb;         // akUO -> שלום
            } else {
                if (IsMine(heb) || Spell.HeOk(heb)) return heb;         // עכAHU -> עכשיו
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
    class Last { public string orig, conv, key, term, word; public bool origHeb, convHeb, auto, caps, spell; public int[] keys; public int fixKind = -1; public string before; /* המילה שלפניה */ }
    static string prevWord; // המילה העברית הקודמת, אם אחריה רווח (רק להקשר: עם/אם, לא/לו ודירוג הצעות, בזיכרון בלבד)
    static string prevPrev; // המילה שלפניה, אם גם היא עברית ואחריה רווח. תקפה רק כש-prevWord לא null
    static string prevEng;  // המילה האנגלית הקודמת (כפי שהוקלדה) שנשארה באנגלית, אם אחריה רווח והיא תחילת רצף אנגלי: to לפני tbh (אני). בזיכרון בלבד
    static int engRun;      // כמה מילים אנגליות שנשארו אנגליות רצופות לפני המילה הנוכחית (prevEng רק כשזו הראשונה)
    static string prevNunEng, prevNunHeb; // כןס שהפכה ל-fix: מה שעל המסך והקריאה בעברית (כוס). רק למילה הבאה, בזיכרון בלבד
    static void ForgetPrev() { prevWord = null; prevEng = null; engRun = 0; prevEn = null; prevNunEng = prevNunHeb = null; }
    // המילה שעל המסך ומה שלפניה, להקשר של המילה הבאה. אחרי פיצול (בין מילים) אלה שתי מילים
    static void SetPrev(string shown, string before) {
        int sp = shown.LastIndexOf(' ');
        prevWord = shown.Substring(sp + 1);
        prevPrev = sp < 0 ? before : shown.Substring(0, sp);
    }
    // האם המילה האנגלית שנשארה (to) היא בעצם עברית נפוצה ותקינה (אם)? מחזיר את הצורה העברית, או null. בודק איות, לכן מחוץ ל-hook
    static string PrevEngHeb(string eng) {
        if (eng == null || eng.Length < 2 || !IsLetters(eng) || ignore.Contains(eng)) return null;
        var sb = new StringBuilder();
        foreach (char c in eng) sb.Append(EngToHeb(c));
        string heb = sb.ToString();
        if (SkipRude(eng, heb) || TechWord(eng, heb) || (!IsMine(heb) && Freq(FixFinals(heb)) < KnownFreq) || !ValidHeb(heb)) return null;
        return heb;
    }
    static Last last;
    static HashSet<string> ignore = new HashSet<string>();
    static string ignorePath;
    static int minLetters = 2; static bool reverse = true;
    static HashSet<string> excluded = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    static Dictionary<uint, string> pidNames = new Dictionary<uint, string>();
    static readonly uint ownPid = (uint)Process.GetCurrentProcess().Id;

    static bool Dn(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

    static uint FgThread(IntPtr fg) { uint pid; return GetWindowThreadProcessId(fg, out pid); }
    static IntPtr FocusWnd(IntPtr fg) {
        var gi = new GUITHREADINFO(); gi.cbSize = Marshal.SizeOf(typeof(GUITHREADINFO));
        return GetGUIThreadInfo(FgThread(fg), ref gi) ? gi.focus : IntPtr.Zero;
    }
    static int LangOf(IntPtr fg) { return (int)((long)GetKeyboardLayout(FgThread(fg)) & 0x3FF); }

    static bool IsBlocked(IntPtr fg) {
        uint pid; GetWindowThreadProcessId(fg, out pid);
        if (pid == ownPid) return true; // החלונות של HebFix עצמו (הקלדת מילה למילון): בלי תיקון אוטומטי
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

    static void ResetAll() { buf.Clear(); last = null; ForgetPrev(); wordWnd = IntPtr.Zero; HideBar(); }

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
            // לחיצה על חלון ההצעות לא מאפסת את המצב (הלחיצה עצמה בוחרת הצעה)
            if ((m == 0x201 || m == 0x204 || m == 0x207) && !(BarShown() && bar.Bounds.Contains(Cursor.Position))) ResetAll();
        }
        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    static bool OnKeyDown(int vk) {
        bool shift = Dn(0x10), ctrl = Dn(0x11), alt = Dn(0x12), win = Dn(0x5B) || Dn(0x5C);
        if (vk == 0x20 && ctrl && shift && !alt && !win) {
            if (paused) return false;
            HideBar();
            HotkeyAsync();
            return true;
        }
        // Ctrl+Shift+1..4: בחירת הצעה מהחלון שבתחתית המסך
        if (ctrl && shift && !alt && !win && vk >= 0x31 && vk < 0x31 + MaxOptions + 1 && !paused && BarShown()) {
            PickAsync(vk - 0x31);
            return true;
        }
        if (paused) return false;
        if (vk == 0x10 || vk == 0xA0 || vk == 0xA1 || vk == 0x11 || vk == 0xA2 || vk == 0xA3) return false;
        if (vk == 0x14) { last = null; return false; } // Caps Lock באמצע מילה: המילה נמשכת, כל מקש זוכר את מצב ה-Caps שלו
        if (vk == 0x12 || vk == 0xA4 || vk == 0xA5 || vk == 0x5B || vk == 0x5C) { ResetAll(); return false; }
        if (ctrl || alt || win) { ResetAll(); return false; }
        if (vk >= 0xA6 && vk <= 0xB7) return false; // מקשי מדיה

        IntPtr fg = GetForegroundWindow();
        if (fg != wordWnd) { ResetAll(); wordWnd = fg; }

        // Backspace מיד אחרי תיקון כתיב אוטומטי: מחזיר את מה שהוקלד, בלי תו הסיום, וממשיכים את המילה
        if (vk == 0x08 && last != null && last.auto && last.spell && buf.Count == 0) {
            Last l = last; last = null; HideBar();
            Replace(l.conv.Length, l.orig.Substring(0, l.orig.Length - l.term.Length), 0);
            CountFix(l.fixKind, -1);
            ignore.Add(l.key); // עד היציאה מ-HebFix לא מתקנים שוב את המילה הזו (Ctrl+Shift+Space שומר לתמיד)
            buf.AddRange(l.keys);
            ForgetPrev();
            return true;
        }
        last = null;

        if (vk == 0x08) {
            if (buf.Count > 0) buf.RemoveAt(buf.Count - 1);
            else { ForgetPrev(); HideBar(); } // חוזרים למילה הקודמת: ההקשר וההצעות כבר לא נכונים
            return false;
        }
        if (IsTerminator(vk, shift)) return OnTerminator(vk, shift, fg);
        if (IsWordKey(vk)) {
            bool caps = (GetKeyState(0x14) & 1) != 0;
            buf.Add(vk | (shift ? SH : 0) | (caps ? CP : 0));
            return false;
        }
        if (IsPrintable(vk)) { buf.Add(-1); return false; }
        buf.Clear(); ForgetPrev(); HideBar(); // חצים, Delete וכו': הסמן זז
        return false;
    }

    static bool OnTerminator(int vk, bool shift, IntPtr fg) {
        int[] keys = buf.ToArray(); buf.Clear();
        string prev = prevWord, pp = prev == null ? null : prevPrev; prevWord = null;
        string pEng = prevEng; int pRun = engRun; prevEng = null; engRun = 0; // מוגדרים מחדש בסוף, רק אם המילה הזו נשארה אנגלית
        string prevE = prevEn, ppE = prevE == null ? null : prevEnPrev; prevEn = null;
        string nunEng = prevNunEng, nunHeb = prevNunHeb; prevNunEng = prevNunHeb = null;
        HideBar();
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

        var l = new Last(); l.origHeb = isHeb; l.before = prev;
        Func<string> decide;   // מחזיר את המילה המתוקנת, או null
        string manual;         // ההמרה ל-Ctrl+Shift+Space אם לא תוקן אוטומטית
        SpellResult sr = null; // תיקון כתיב או הצעות (המילה נשארת בעברית)
        string prevEngHeb = null; // הצורה העברית של המילה האנגלית הקודמת, אם גם היא צריכה להתהפך
        string nunCand = null;    // הקריאה בעברית של מילה שהומרה לאנגלית (כוס ל-fix)
        if (kind == 0) {
            l.orig = isEng ? eng + tE : heb + tH;
            l.key = eng;
            manual = isEng ? heb : eng;
            enHere = isEng && !CodeApp(fg);
            decide = () => {
                string r = isEng ? DecidePlain(eng, heb, true, letters, prevE, ppE, tE, out sr) : DecidePlain(eng, heb, false, letters, prev, pp, tH, out sr);
                // tbh הומרה ל"אני" והמילה שלפניה (to) נשארה באנגלית: בודקים אם to היא בעצם "אם"
                if (isEng && r != null && r == heb && sr == null && pEng != null) prevEngHeb = PrevEngHeb(pEng);
                if (!isEng && r != null && r == eng && sr == null) nunCand = NunPending(eng, heb);
                return r;
            };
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
        SpellResult res = null;
        bool blocked = IsBlocked(fg);
        bool decided = false;
        if (!blocked) {
            var task = Task.Run(decide); // בדיקת איות מחוץ ל-hook
            if (task.Wait(400)) { fix = task.Result; res = sr; decided = true; } // אם הבדיקה לא הסתיימה בזמן, אין תיקון
        }
        l.auto = fix != null;
        bool spelled = res != null;
        bool enSpell = spelled && res.En; // תיקון באנגלית: המילה נשארת באנגלית
        l.spell = spelled && l.auto;
        if (spelled) { l.key = enSpell ? eng : heb; l.keys = keys; l.term = enSpell ? tE : tH; l.word = enSpell ? eng : heb; }
        string conv = fix ?? manual;
        l.convHeb = enSpell ? false : l.spell || conv == heb;
        l.conv = conv + (l.convHeb ? tH : tE);
        int back = keys.Length;
        if (spelled && res.PrevFix != null) {
            // עם/אם, לא/לו או a/an במילה הקודמת: מחליפים את שתי המילים
            string pw = enSpell ? prevE : prev;
            l.orig = pw + " " + l.orig;
            l.conv = res.PrevFix + " " + l.conv;
            l.key = pw + " " + (enSpell ? eng : heb);
            back += pw.Length + 1;
        }
        bool prevEngFixed = false;
        if (prevEngHeb != null && kind == 0 && isEng && l.auto && l.convHeb && !l.origHeb && !spelled) {
            // to tbh -> אם אני: המילה הקודמת נשארה באנגלית כי היא מילה באנגלית, אבל ההמשך הוא עברית. מחליפים את שתיהן
            prevEngFixed = true;
            l.orig = pEng + " " + l.orig;
            l.conv = prevEngHeb + " " + l.conv;
            back += pEng.Length + 1;
        }
        // כןס מים: המילה הבאה מראה שהקודמת, שהפכה ל-fix, הייתה כוס. מחליפים את שתיהן
        bool nunFixed = false;
        string next = nunEng != null && kind == 0 && decided ? NunNextWord(isEng, heb, fix, res) : null;
        if (next != null && NunNextHeb(nunHeb, next)) {
            nunFixed = true;
            conv = next;
            l.orig = nunEng + " " + l.orig;
            l.conv = nunHeb + " " + next + tH;
            l.key = nunHeb + " " + next.Split(' ')[0]; // הביטול נשמר לשתי המילים, לא למילה הנוכחית לבדה
            l.auto = true; l.convHeb = true;
            back += nunEng.Length + 1;
        }
        if (tE != null) last = l;

        // מה שעל המסך עכשיו, לצורך ההקשר של המילה הבאה
        bool hebNow = l.auto ? l.convHeb : isHeb;
        if (kind == 0 && tE == " " && hebNow && !blocked)
            SetPrev(l.auto ? conv : heb, spelled && res.PrevFix != null ? res.PrevFix : (prevEngFixed ? prevEngHeb : nunFixed ? nunHeb : prev));
        // כןס שהפכה ל-fix ואחריה רווח: המילה הבאה תכריע
        if (kind == 0 && isHeb && l.auto && !l.convHeb && nunCand != null && decided && tE == " ") { prevNunEng = conv; prevNunHeb = nunCand; }
        // מילה אנגלית שנשארה אנגלית ואחריה רווח: אולי המילה הבאה תתברר כעברית, ואז גם היא הייתה עברית. רק מילה ראשונה ברצף אנגלי
        if (kind == 0 && isEng && !l.auto && !blocked && tE == " ") { prevEng = pRun == 0 ? eng : null; engRun = pRun + 1; }
        // מילה שתוקנה באנגלית (dont -> don't) היא חלק מהרצף האנגלי: המילה שאחריה לא הראשונה בו
        else if (kind == 0 && enSpell && l.auto && tE == " ") engRun = pRun + 1;
        if (kind == 0 && tE == " " && !hebNow && !blocked && IsLetters(eng)) {
            prevEn = (l.auto ? conv : eng).ToLowerInvariant();
            prevEnPrev = enSpell && res.PrevFix != null ? res.PrevFix : prevE;
        }

        // חלון ההצעות: במצב אוטומטי רק כשיש עוד אפשרויות (ואז גם המילה המקורית), אחרת כל ההצעות
        List<string> opts = null;
        if (spelled && res.PrevFix == null && !nunFixed && tE != null) {
            opts = new List<string>();
            foreach (string o in res.Options) if (o != fix) opts.Add(o);
            if (l.auto && opts.Count == 0) opts = null;
        }
        l.fixKind = kind != 0 ? 3 : nunFixed || (spelled && (res.PrevFix != null || res.Grammar)) ? 2 : spelled ? 1 : 0; // סוג התיקון למונה, גם להצעה שתיבחר מהחלון
        if (opts != null) ShowBar(l, opts, fg, res.Unknown && CleanWord(heb) != null);

        if (!l.auto) return false;

        SwitchLayout(l.convHeb);
        Replace(back, l.conv, tE == null ? vk : 0, l.caps);
        CountFix(l.fixKind, 1);
        if (opts == null) {
            // מה שהוקלד ומה שתוקן, בלי תו הסיום (null = לא צורף תו)
            string origTerm = l.caps || isEng ? tE : tH, convTerm = l.convHeb ? tH : tE;
            string was = l.orig.Substring(0, l.orig.Length - (origTerm ?? "").Length);
            string now = l.conv.Substring(0, l.conv.Length - (convTerm ?? "").Length);
            string msg = ""; // שורות נוספות, מתחת לשורת התיקון
            if (l.convHeb != l.origHeb) msg = l.convHeb ? "המקלדת הוחלפה לעברית" : "המקלדת הוחלפה לאנגלית";
            if (l.caps) msg += (msg.Length > 0 ? "\n" : "") + "Caps Lock כובה";
            Notify(was, now, msg);
        }
        return true; // מקש הסיום נבלע ונשלח מחדש אחרי התיקון
    }

    // ---------- קיצור מקשים ----------
    static async void HotkeyAsync() {
        try {
            for (int i = 0; i < 150 && (Dn(0x10) || Dn(0x11) || Dn(0x12)); i++) await Task.Delay(20);
            IntPtr fg = GetForegroundWindow();
            if (fg != wordWnd) { buf.Clear(); last = null; }
            ForgetPrev();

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
                    CountFix(l.fixKind, -1);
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

    // הודעה צפה עם פינות מעוגלות ו-✓ מונפש. חלון שכבה עם שקיפות לכל פיקסל (UpdateLayeredWindow),
    // כך שהקצוות והטקסט חלקים, וההיעלמות ההדרגתית לא מטשטשת את הטקסט
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLENDFUNCTION { public byte op, flags, alpha, format; }
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dst, ref Point pt, ref Size sz, IntPtr src, ref Point srcPt, int key, ref BLENDFUNCTION blend, int flags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);

    // ציור ההודעה, בנפרד מהחלון (אפשר לבדוק אותו בלי מסך)
    public class ToastArt {
        static readonly Color Fill = Color.FromArgb(0, 102, 204);
        static readonly Color Dim = Color.FromArgb(205, 225, 245);
        const string Hint = "Ctrl+Shift+Space לביטול";
        readonly string was, now;   // השורה הראשונה: מה שהוקלד (מחוק) ← התיקון
        readonly float wasW, nowW, pad;
        readonly string[] lines;    // שורות נוספות
        readonly Font main, small;
        readonly int textW, lineH, smallH, icon;
        public readonly Size Size;
        public ToastArt(string was, string now, string extra) {
            this.was = was; this.now = now;
            lines = extra.Length == 0 ? new string[0] : extra.Split('\n');
            main = BarForm.BarFont(11.5f); small = BarForm.BarFont(9f);
            using (var bmp = new Bitmap(1, 1)) using (var g = Graphics.FromImage(bmp)) {
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                using (var sf = WordFormat(was)) wasW = g.MeasureString(was, main, PointF.Empty, sf).Width;
                using (var sf = WordFormat(now)) nowW = g.MeasureString(now, main, PointF.Empty, sf).Width;
                pad = main.SizeInPoints * g.DpiY / 72 / 6; // הריווח ש-GDI+ מוסיף בצדי שאר השורות
                textW = (int)Math.Ceiling(wasW + S(8) + S(6) + S(8) + nowW + pad * 2);
                foreach (string l in lines) textW = Math.Max(textW, (int)Math.Ceiling(g.MeasureString(l, main).Width));
                textW = Math.Max(textW, (int)Math.Ceiling(g.MeasureString(Hint, small).Width));
                lineH = (int)Math.Ceiling(main.GetHeight(g)); smallH = (int)Math.Ceiling(small.GetHeight(g));
            }
            icon = S(26);
            Size = new Size(S(16) + icon + S(12) + textW + S(18), Math.Max(icon + S(20), (1 + lines.Length) * lineH + smallH + S(20)));
        }
        // כל מילה מצוירת לבד: עם אות עברית מימין לשמאל, אחרת משמאל לימין (כדי ש-",usv" יישאר עם הפסיק משמאל)
        static StringFormat WordFormat(string s) {
            var sf = (StringFormat)StringFormat.GenericTypographic.Clone();
            sf.FormatFlags |= StringFormatFlags.NoWrap | StringFormatFlags.MeasureTrailingSpaces;
            foreach (char c in s) if (c >= 'א' && c <= 'ת') { sf.FormatFlags |= StringFormatFlags.DirectionRightToLeft; break; }
            return sf;
        }
        // מה שהוקלד (מעומעם ועם קו חוצה), חץ שמאלה והתיקון, מימין לשמאל. ממוקמים ידנית כדי ש-bidi לא יחליף את הסדר
        void DrawFix(Graphics g, float right, float y) {
            FontFamily f = main.FontFamily;
            float em = main.SizeInPoints * g.DpiY / 72;
            // בערך אמצע גובה האותיות
            float mid = y + em * f.GetCellAscent(main.Style) / f.GetEmHeight(main.Style) - em * 0.28f;
            float x = right - pad - wasW;
            using (var dim = new SolidBrush(Dim)) {
                using (var sf = WordFormat(was)) g.DrawString(was, main, dim, new RectangleF(x, y, wasW, lineH), sf);
                using (var pen = new Pen(Dim, Math.Max(1f, 1.5f * dpiScale))) g.DrawLine(pen, x, mid, x + wasW, mid);
            }
            // חץ מצויר ולא תו, כי ">" עלול להתהפך
            x -= S(8) + S(6);
            using (var pen = new Pen(Dim, Math.Max(1f, 1.5f * dpiScale))) {
                pen.StartCap = System.Drawing.Drawing2D.LineCap.Round; pen.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                pen.LineJoin = System.Drawing.Drawing2D.LineJoin.Round;
                g.DrawLines(pen, new[] { new PointF(x + S(6), mid - S(5)), new PointF(x, mid), new PointF(x + S(6), mid + S(5)) });
            }
            x -= S(8) + nowW;
            using (var sf = WordFormat(now)) g.DrawString(now, main, Brushes.White, new RectangleF(x, y, nowW, lineH), sf);
        }
        static System.Drawing.Drawing2D.GraphicsPath Round(RectangleF r, float rad) {
            var p = new System.Drawing.Drawing2D.GraphicsPath();
            float d = rad * 2;
            p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }
        static double Ease(double x) { return 1 - Math.Pow(1 - x, 3); }
        static double Dist(PointF a, PointF b) { return Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y)); }
        static PointF Lerp(PointF a, PointF b, double f) { return new PointF((float)(a.X + (b.X - a.X) * f), (float)(a.Y + (b.Y - a.Y) * f)); }

        // check: 0..1 התקדמות ההנפשה של ה-✓
        public Bitmap Draw(double check) {
            var bmp = new Bitmap(Size.Width, Size.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp)) {
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                g.Clear(Color.Transparent);
                using (var path = Round(new RectangleF(0.5f, 0.5f, Size.Width - 1, Size.Height - 1), S(12)))
                using (var b = new SolidBrush(Fill)) g.FillPath(b, path);

                // ✓ בעיגול מימין: העיגול גדל, ואז הסימן נמתח
                float cx = Size.Width - S(16) - icon / 2f, cy = Size.Height / 2f;
                double grow = Ease(Math.Min(1.0, check / 0.45));
                float r = (float)(icon / 2.0 * (0.6 + 0.4 * grow));
                using (var b = new SolidBrush(Color.FromArgb((int)(255 * grow), 255, 255, 255)))
                    g.FillEllipse(b, cx - r, cy - r, r * 2, r * 2);
                double stroke = Ease(Math.Max(0, (check - 0.35) / 0.65));
                if (stroke > 0) {
                    PointF a = new PointF(cx - icon * 0.22f, cy + icon * 0.02f), m = new PointF(cx - icon * 0.06f, cy + icon * 0.17f),
                           e = new PointF(cx + icon * 0.23f, cy - icon * 0.15f);
                    double l1 = Dist(a, m), l2 = Dist(m, e), want = stroke * (l1 + l2);
                    using (var pen = new Pen(Fill, S(3))) {
                        pen.StartCap = System.Drawing.Drawing2D.LineCap.Round; pen.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                        pen.LineJoin = System.Drawing.Drawing2D.LineJoin.Round;
                        if (want <= l1) g.DrawLine(pen, a, Lerp(a, m, want / l1));
                        else g.DrawLines(pen, new[] { a, m, Lerp(m, e, (want - l1) / l2) });
                    }
                }

                // טקסט מיושר לימין, משמאל לסימן
                using (var sf = new StringFormat(StringFormatFlags.DirectionRightToLeft | StringFormatFlags.NoWrap)) {
                    float right = Size.Width - S(16) - icon - S(12);
                    float y = (Size.Height - ((1 + lines.Length) * lineH + smallH)) / 2f;
                    DrawFix(g, right, y); y += lineH;
                    foreach (string l in lines) {
                        g.DrawString(l, main, Brushes.White, new RectangleF(right - textW, y, textW, lineH), sf); y += lineH;
                    }
                    using (var dim = new SolidBrush(Dim))
                        g.DrawString(Hint, small, dim, new RectangleF(right - textW, y, textW, smallH), sf);
                }
            }
            return bmp;
        }
    }

    class ToastForm : Form {
        const int ShowMs = 3500, CheckMs = 450, FadeMs = 500;
        readonly System.Windows.Forms.Timer tick;
        readonly Stopwatch clock = new Stopwatch();
        ToastArt art;
        Point pos;

        public ToastForm() {
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
            tick = new System.Windows.Forms.Timer { Interval = 16 };
            tick.Tick += delegate { Frame(); };
            MouseDown += delegate { Stop(); };
        }
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams {
            // LAYERED | NOACTIVATE | TOOLWINDOW | TOPMOST: לא לוקח פוקוס מהחלון שבו מקלידים
            get { var p = base.CreateParams; p.ExStyle |= 0x80000 | 0x08000000 | 0x80 | 0x8; return p; }
        }
        void Stop() { tick.Stop(); clock.Reset(); Hide(); }

        public void Pop(string was, string now, string extra, Point caret, bool hasCaret, Rectangle area) {
            art = new ToastArt(was, now, extra);
            Size size = art.Size;
            int x, y;
            if (hasCaret) {
                x = caret.X - size.Width / 2; y = caret.Y + S(8);
                if (y + size.Height > area.Bottom) y = caret.Y - size.Height - S(32);
            } else {
                x = area.Right - size.Width - S(16); y = area.Bottom - size.Height - S(16);
            }
            x = Math.Max(area.Left, Math.Min(x, area.Right - size.Width));
            y = Math.Max(area.Top, Math.Min(y, area.Bottom - size.Height));
            pos = new Point(x, y);
            Bounds = new Rectangle(pos, size);
            if (!Visible) Show();
            clock.Restart();
            Frame();
            tick.Start();
        }

        void Frame() {
            long t = clock.ElapsedMilliseconds;
            if (art == null || t >= ShowMs + FadeMs) { Stop(); return; }
            double check = Math.Min(1.0, t / (double)CheckMs);
            double alpha = t <= ShowMs ? 1.0 : 1.0 - (t - ShowMs) / (double)FadeMs;
            alpha = Math.Min(alpha, Math.Min(1.0, t / 150.0)); // הופעה מהירה
            using (Bitmap bmp = art.Draw(check)) Push(bmp, (byte)Math.Round(245 * alpha));
        }

        void Push(Bitmap bmp, byte alpha) {
            IntPtr screen = GetDC(IntPtr.Zero), mem = CreateCompatibleDC(screen), hbmp = IntPtr.Zero, old = IntPtr.Zero;
            try {
                hbmp = bmp.GetHbitmap(Color.FromArgb(0));
                old = SelectObject(mem, hbmp);
                var blend = new BLENDFUNCTION { op = 0, flags = 0, alpha = alpha, format = 1 }; // AC_SRC_OVER, AC_SRC_ALPHA
                Point src = Point.Empty, p = pos; Size s = art.Size;
                UpdateLayeredWindow(Handle, screen, ref p, ref s, mem, ref src, 0, ref blend, 2); // ULW_ALPHA
            } finally {
                if (old != IntPtr.Zero) SelectObject(mem, old);
                if (hbmp != IntPtr.Zero) DeleteObject(hbmp);
                DeleteDC(mem); ReleaseDC(IntPtr.Zero, screen);
            }
        }
    }

    // תמונה של ההודעה לבדיקה (build/preview)
    public static void SaveToastPreview(string was, string now, string extra, double check, string path, string fontFile) {
        fontPath = fontFile;
        using (var b = new ToastArt(was, now, extra).Draw(check)) b.Save(path, System.Drawing.Imaging.ImageFormat.Png);
    }

    static void Notify(string was, string now, string extra) {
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
                toast.Pop(was, now, extra, pt, hasCaret, area);
            } catch { }
        }));
    }
    // ---------- מונה תיקונים ----------
    // כמה תיקונים HebFix עשה, לפי יום וסוג. נשמרים רק תאריכים ומספרים (stats.txt בתיקיית ההתקנה), אף מילה שהוקלדה.
    // ביטול תיקון (Backspace או Ctrl+Shift+Space) מוריד אותו מהספירה
    const int FixKinds = 4, SecondsPerFix = 4; // הערכה: מחיקה והקלדה מחדש של מילה
    static readonly string[] FixKindNames = { "עברית / אנגלית", "שגיאות כתיב", "דקדוק והקשר", "Caps Lock" };
    static readonly int[] Milestones = { 100, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000 };
    static readonly System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;
    static readonly object statsLock = new object();
    static readonly SortedDictionary<string, int[]> stats = new SortedDictionary<string, int[]>(StringComparer.Ordinal);
    static string statsPath, statsSince;
    static bool statsDirty, statsBalloon;
    static StatsForm statsForm;

    public static void LoadStats(string path) {
        statsPath = path;
        lock (statsLock) {
            stats.Clear(); statsSince = null; statsDirty = false;
            if (path == null || !File.Exists(path)) return;
            try {
                foreach (var line in File.ReadAllLines(path)) {
                    var p = line.Trim().Split(' ');
                    if (p.Length == 1 && p[0].StartsWith("since=")) { statsSince = p[0].Substring(6); continue; }
                    DateTime d;
                    if (p.Length < 1 + FixKinds || !DateTime.TryParseExact(p[0], "yyyy-MM-dd", Inv, System.Globalization.DateTimeStyles.None, out d)) continue;
                    var a = new int[FixKinds];
                    for (int i = 0; i < FixKinds; i++) { int.TryParse(p[1 + i], out a[i]); if (a[i] < 0) a[i] = 0; }
                    stats[p[0]] = a;
                }
            } catch { }
        }
    }
    static void SaveStats() {
        if (statsPath == null) return;
        var lines = new List<string>();
        lock (statsLock) {
            if (!statsDirty) return;
            if (statsSince != null) lines.Add("since=" + statsSince);
            foreach (var kv in stats) {
                var sb = new StringBuilder(kv.Key);
                foreach (int x in kv.Value) sb.Append(' ').Append(x.ToString(Inv));
                lines.Add(sb.ToString());
            }
            statsDirty = false;
        }
        try { File.WriteAllLines(statsPath, lines.ToArray()); } catch { }
    }
    // kind: 0 פריסה, 1 כתיב, 2 הקשר (אם/עם, לא/לו), 3 Caps Lock. delta: 1 תיקון, -1 ביטול
    static void CountFix(int kind, int delta) {
        if (kind < 0 || kind >= FixKinds) return;
        int total;
        lock (statsLock) {
            string d = DateTime.Now.ToString("yyyy-MM-dd", Inv);
            int[] a;
            if (!stats.TryGetValue(d, out a)) {
                if (delta < 0) return;
                a = new int[FixKinds]; stats[d] = a;
                while (stats.Count > 730) { string oldest = null; foreach (string k in stats.Keys) { oldest = k; break; } stats.Remove(oldest); }
            }
            a[kind] = Math.Max(0, a[kind] + delta);
            if (statsSince == null) statsSince = d;
            statsDirty = true;
            total = TotalFixes();
        }
        if (ui == null) return;
        ui.BeginInvoke(new Action(() => {
            try {
                UpdateTrayText();
                if (statsForm != null && !statsForm.IsDisposed) statsForm.Invalidate();
                if (delta > 0 && Array.IndexOf(Milestones, total) >= 0 && tray != null) {
                    statsBalloon = true;
                    tray.ShowBalloonTip(6000, "HebFix: \u200F" + total.ToString("N0", Inv) + " תיקונים!\u200F",
                        "חסכת בערך " + SavedText(total) + " של מחיקה והקלדה מחדש. לחיצה לפרטים.", ToolTipIcon.Info);
                }
            } catch { }
        }));
    }
    static int TotalFixes() { int t = 0; foreach (var a in stats.Values) foreach (int x in a) t += x; return t; }
    static int DayTotal(DateTime d) {
        int[] a; int t = 0;
        if (stats.TryGetValue(d.ToString("yyyy-MM-dd", Inv), out a)) foreach (int x in a) t += x;
        return t;
    }
    internal static string SavedText(int fixes) {
        int min = (int)Math.Round(fixes * SecondsPerFix / 60.0);
        if (min < 1) return "פחות מדקה";
        if (min < 60) return min == 1 ? "דקה" : min + " דקות";
        int h = min / 60, m = min % 60;
        string hs = h == 1 ? "שעה" : h == 2 ? "שעתיים" : h.ToString("N0", Inv) + " שעות";
        return m == 0 ? hs : hs + " ו-" + (m == 1 ? "דקה" : m + " דקות");
    }
    static void UpdateTrayText() {
        if (tray == null) return;
        int t; lock (statsLock) t = TotalFixes();
        string s = paused ? "HebFix - מושהה" : "HebFix - פעיל";
        if (t > 0) s += " \u00B7 " + t.ToString("N0", Inv) + " תיקונים";
        tray.Text = s.Length > 63 ? s.Substring(0, 63) : s;
    }
    public class StatsSnap {
        public int Total, Today, Week, Month;
        public int[] ByKind = new int[FixKinds], Days = new int[14];
        public DateTime[] DayDates = new DateTime[14];
        public string Since;
    }
    static StatsSnap TakeSnap() {
        var s = new StatsSnap(); DateTime today = DateTime.Today;
        lock (statsLock) {
            foreach (var a in stats.Values) for (int i = 0; i < FixKinds; i++) s.ByKind[i] += a[i];
            foreach (int x in s.ByKind) s.Total += x;
            for (int i = 0; i < 30; i++) { int v = DayTotal(today.AddDays(-i)); if (i == 0) s.Today = v; if (i < 7) s.Week += v; s.Month += v; }
            for (int i = 0; i < 14; i++) { s.DayDates[i] = today.AddDays(i - 13); s.Days[i] = DayTotal(s.DayDates[i]); }
            s.Since = statsSince;
        }
        return s;
    }
    static void ShowStats() {
        if (ui == null) return;
        ui.BeginInvoke(new Action(() => {
            try {
                SaveStats();
                if (statsForm == null || statsForm.IsDisposed) statsForm = new StatsForm();
                statsForm.Show(); statsForm.Activate();
            } catch { }
        }));
    }
    // תמונה של החלון (לאתר ולבדיקה), בלי להציג אותו
    public static void SaveStatsPreview(string path, string fontFile, string statsFile) {
        fontPath = fontFile;
        LoadStats(statsFile);
        StatsSnap s = TakeSnap();
        Size sz = StatsArt.FullSize;
        using (var bmp = new Bitmap(sz.Width, sz.Height)) {
            using (var g = Graphics.FromImage(bmp)) StatsArt.Paint(g, s);
            bmp.Save(path, System.Drawing.Imaging.ImageFormat.Png);
        }
    }

    class StatsForm : Form {
        public StatsForm() {
            Text = "HebFix - כמה תיקנתי"; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.CenterScreen;
            ClientSize = StatsArt.FullSize; DoubleBuffered = true; KeyPreview = true; BackColor = Color.White;
            try { Icon = MakeIcon(true); } catch { }
            KeyDown += (o, e) => { if (e.KeyCode == Keys.Escape) Close(); };
            MouseDown += (o, e) => {
                if (e.Button != MouseButtons.Left) return;
                if (StatsArt.CloseBox.Contains(e.Location)) { Close(); return; }
                ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero); // גרירה מכל מקום בחלון
            };
            MouseMove += (o, e) => { Cursor = StatsArt.CloseBox.Contains(e.Location) ? Cursors.Hand : Cursors.Default; };
        }
        protected override CreateParams CreateParams { get { var cp = base.CreateParams; cp.ClassStyle |= 0x20000; return cp; } } // צל
        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            try { int round = 2; DwmSetWindowAttribute(Handle, 33, ref round, 4); } catch { } // פינות מעוגלות (Windows 11)
        }
        protected override void OnPaint(PaintEventArgs e) { StatsArt.Paint(e.Graphics, TakeSnap()); }
        [DllImport("user32.dll")] static extern bool ReleaseCapture();
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
    }

    static class StatsArt {
        internal static readonly Color Blue = Color.FromArgb(0, 102, 204), Tile = Color.FromArgb(243, 246, 250), Ink = Color.FromArgb(28, 33, 40),
            Gray = Color.FromArgb(105, 115, 128), Track = Color.FromArgb(226, 232, 240), Soft = Color.FromArgb(158, 196, 238),
            HeadSub = Color.FromArgb(214, 230, 250);
        static readonly string[] DayLetters = { "א", "ב", "ג", "ד", "ה", "ו", "ש" };
        internal static Size FullSize { get { return new Size(S(440), S(752)); } }
        internal static Rectangle CloseBox { get { return new Rectangle(S(10), S(10), S(32), S(32)); } }

        internal static System.Drawing.Drawing2D.GraphicsPath Round(RectangleF r, float rad) {
            var p = new System.Drawing.Drawing2D.GraphicsPath();
            float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
            if (d <= 0) { p.AddRectangle(r); return p; }
            p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }
        internal static void Fill(Graphics g, Color c, RectangleF r, float rad) {
            using (var b = new SolidBrush(c)) using (var p = Round(r, rad)) g.FillPath(b, p);
        }
        // align: 0 ימין, 1 מרכז, 2 שמאל
        static void Text(Graphics g, string t, float size, Color c, RectangleF r, int align) {
            using (var f = BarForm.BarFont(size)) Text(g, t, f, c, r, align, true);
        }
        // rtl = false: מילה באנגלית, כדי שפיסוק בקצה שלה לא יעבור צד
        internal static void Text(Graphics g, string t, Font f, Color c, RectangleF r, int align, bool rtl) {
            using (var b = new SolidBrush(c))
            using (var sf = new StringFormat(StringFormatFlags.NoWrap)) {
                if (rtl) sf.FormatFlags |= StringFormatFlags.DirectionRightToLeft;
                else if (align != 1) align = 2 - align; // משמאל לימין Near הוא שמאל
                sf.Alignment = align == 0 ? StringAlignment.Near : align == 1 ? StringAlignment.Center : StringAlignment.Far;
                sf.LineAlignment = StringAlignment.Center;
                sf.Trimming = StringTrimming.EllipsisCharacter;
                g.DrawString(t, f, b, r, sf);
            }
        }
        static string N(int n) { return n.ToString("N0", Inv); }

        public static void Paint(Graphics g, StatsSnap s) {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            int W = FullSize.Width, H = FullSize.Height, m = S(22);
            g.Clear(Color.White);

            // כותרת כחולה: המספר הגדול
            using (var b = new SolidBrush(Blue)) g.FillRectangle(b, 0, 0, W, S(206));
            Text(g, "\u2715", 13f, HeadSub, CloseBox, 1);
            Text(g, "HebFix", 10.5f, HeadSub, new RectangleF(W - m - S(120), S(14), S(120), S(24)), 0);
            Text(g, N(s.Total), 42f, Color.White, new RectangleF(0, S(38), W, S(78)), 1);
            Text(g, s.Total == 1 ? "תיקון אחד בשבילך" : "תיקונים בשבילך", 14f, Color.White, new RectangleF(0, S(114), W, S(30)), 1);
            string sub;
            if (s.Total == 0) sub = "כל מילה ש-HebFix יתקן תיספר כאן";
            else {
                sub = "חסכת בערך " + SavedText(s.Total);
                DateTime since;
                if (s.Since != null && DateTime.TryParseExact(s.Since, "yyyy-MM-dd", Inv, System.Globalization.DateTimeStyles.None, out since))
                    sub = "מאז " + since.ToString("d.M.yyyy", Inv) + " \u00B7 " + sub;
            }
            Text(g, sub, 10.5f, HeadSub, new RectangleF(m, S(150), W - 2 * m, S(26)), 1);

            // שלוש קוביות: היום, שבוע, חודש (מימין לשמאל)
            int gap = S(10), tw = (W - 2 * m - 2 * gap) / 3, ty = S(226), th = S(84);
            int[] vals = { s.Today, s.Week, s.Month };
            string[] names = { "היום", "7 ימים אחרונים", "30 ימים אחרונים" };
            for (int i = 0; i < 3; i++) {
                float x = W - m - (i + 1) * tw - i * gap;
                var r = new RectangleF(x, ty, tw, th);
                Fill(g, Tile, r, S(12));
                Text(g, N(vals[i]), 22f, Blue, new RectangleF(x, ty + S(10), tw, S(40)), 1);
                Text(g, names[i], 9.5f, Gray, new RectangleF(x, ty + S(52), tw, S(22)), 1);
            }

            // לפי סוג: פס לכל סוג, מתמלא מימין
            int y = S(334);
            Text(g, "לפי סוג", 11.5f, Ink, new RectangleF(m, y, W - 2 * m, S(26)), 0);
            y += S(34);
            int max = 1; foreach (int v in s.ByKind) max = Math.Max(max, v);
            for (int k = 0; k < FixKinds; k++) {
                Text(g, FixKindNames[k], 10.5f, Ink, new RectangleF(m + S(80), y, W - 2 * m - S(80), S(22)), 0);
                Text(g, N(s.ByKind[k]), 10.5f, Gray, new RectangleF(m, y, S(80), S(22)), 2);
                var track = new RectangleF(m, y + S(25), W - 2 * m, S(8));
                Fill(g, Track, track, S(4));
                if (s.ByKind[k] > 0) {
                    float fw = Math.Max(S(8), track.Width * s.ByKind[k] / max);
                    Fill(g, Blue, new RectangleF(track.Right - fw, track.Y, fw, track.Height), S(4));
                }
                y += S(44);
            }

            // 14 הימים האחרונים: היום מימין, בכחול
            y += S(6);
            Text(g, "14 הימים האחרונים", 11.5f, Ink, new RectangleF(m, y, W - 2 * m, S(26)), 0);
            int top = y + S(36), bottom = y + S(126);
            int dmax = 1; foreach (int v in s.Days) dmax = Math.Max(dmax, v);
            float col = (W - 2f * m) / 14f, bw = col * 0.58f;
            for (int i = 0; i < 14; i++) {
                bool today = i == 13;
                float cx = m + col * i + col / 2f;
                int v = s.Days[i];
                float h = v == 0 ? S(3) : Math.Max(S(4), (bottom - top) * (float)v / dmax);
                Fill(g, v == 0 ? Track : today ? Blue : Soft, new RectangleF(cx - bw / 2f, bottom - h, bw, h), S(3));
                if (today && v > 0) Text(g, N(v), 8.5f, Blue, new RectangleF(cx - col, bottom - h - S(20), col * 2, S(18)), 1);
                Text(g, DayLetters[(int)s.DayDates[i].DayOfWeek], 8.5f, today ? Blue : Gray, new RectangleF(cx - col / 2f, bottom + S(4), col, S(18)), 1);
            }

            Text(g, "נשמרים רק תאריכים ומספרים. שום מילה שהקלדת לא נשמרת.", 8.5f, Gray, new RectangleF(m, H - S(34), W - 2 * m, S(22)), 1);
        }
    }

    // ---------- חלון הצעות חצי שקוף בתחתית המסך ----------
    // לא לוקח פוקוס: לחיצה על הצעה מחליפה את המילה בחלון שבו מקלידים. גם Ctrl+Shift+1..4
    static BarForm bar;
    static string fontPath;
    static Last barFor;              // המילה שההצעות שייכות לה
    static List<string> barOptions;  // ההצעות, ובמצב אוטומטי בסוף גם המילה המקורית

    static bool BarShown() { return barFor != null && bar != null && bar.Visible; }
    static void HideBar() {
        barFor = null;
        if (bar != null && bar.Visible) { try { bar.Hide(); } catch { } }
    }
    static void ShowBar(Last l, List<string> opts, IntPtr fg, bool canAdd) {
        if (ui == null) return;
        var all = new List<string>(opts);
        if (l.auto) all.Add(l.word); // המילה כפי שהוקלדה, לביטול התיקון
        barFor = l; barOptions = all;
        Screen scr = Screen.FromHandle(fg);
        Rectangle full = scr.Bounds, work = scr.WorkingArea;
        bool auto = l.auto;
        ui.BeginInvoke(new Action(() => {
            try {
                if (barFor != l) return;
                if (bar == null || bar.IsDisposed) bar = new BarForm();
                bar.ShowOptions(all, auto, canAdd, full, work);
            } catch { }
        }));
    }

    static async void PickAsync(int idx) {
        try {
            for (int i = 0; i < 150 && (Dn(0x10) || Dn(0x11) || Dn(0x12)); i++) await Task.Delay(20);
            Pick(idx);
        } catch { }
    }
    // מחליפים את המילה בהצעה. אם כבר התחילו להקליד את המילה הבאה, מקלידים אותה מחדש אחרי ההצעה
    static void Pick(int idx) {
        Last l = barFor;
        if (l == null || barOptions == null || idx >= barOptions.Count) return;
        HideBar();
        string w = barOptions[idx];
        if (ReplaceWord(l, w) && w == l.word) AddIgnore(l.word); // המשתמש בחר במילה שהקליד: לא לתקן אותה שוב
    }
    // כותבים את w במקום המילה שעל המסך. false = לא בטוח להחליף, ולא נגענו בכלום
    static bool ReplaceWord(Last l, string w) {
        IntPtr fg = GetForegroundWindow();
        if (fg != wordWnd) return false;
        foreach (int k in buf) if (k < 0 || (k & (SH | CP)) != 0) return false;
        int[] typed = buf.ToArray();
        string tail = LangOf(fg) == 0x0D ? KeysToHeb(typed) : KeysToEng(typed);
        string screen = l.auto ? l.conv : l.orig;
        Replace(screen.Length + typed.Length, w + l.term + tail, 0);
        bool original = w == l.word;
        if (l.auto && original) CountFix(l.fixKind, -1);       // ביטול התיקון האוטומטי
        else if (!l.auto && !original) CountFix(l.fixKind, 1); // תיקון שנבחר מההצעות
        bool ascii = Regex.IsMatch(w, "^[A-Za-z' ]+$");
        bool split = !ascii && (w.IndexOf(' ') >= 0 || screen.TrimEnd().IndexOf(' ') >= 0); // פיצול נבחר או בוטל
        l.conv = w + l.term; l.convHeb = !ascii; l.auto = !original; l.spell = l.auto;
        if (l.auto) l.orig = l.word + l.term;
        if (typed.Length == 0) {
            last = original ? null : l;
            if (ascii) { prevEn = l.term == " " ? w.ToLowerInvariant() : null; prevWord = null; }
            else if (l.term == " ") SetPrev(w, l.before);
            else prevWord = null;
        } else if (split && prevWord != null) SetPrev(w, l.before); // כבר מקלידים את המילה הבאה: ההקשר שלה הוא מה שנבחר
        return true;
    }
    // "+ הוסף למילון": המילה שהוקלדה תקינה מעכשיו. אם היא תוקנה אוטומטית, מחזירים אותה למסך (בלי להוסיף לרשימת ההתעלמות)
    static async void AddFromBarAsync() {
        try {
            Last l = barFor;
            if (l == null) return;
            for (int i = 0; i < 150 && (Dn(0x10) || Dn(0x11) || Dn(0x12)); i++) await Task.Delay(20);
            if (barFor != l) return; // בינתיים הוקלדה מילה נוספת או שהחלון נסגר
            HideBar();
            bool saved;
            AddMyWord(l.word, out saved); // גם אם כבר נוספה מהחלון "המילון שלי" בינתיים, מחזירים את המילה למסך
            if (l.auto) ReplaceWord(l, l.word);
            if (!saved && tray != null) tray.ShowBalloonTip(5000, "HebFix", NotSavedMsg, ToolTipIcon.Warning);
        } catch { }
    }

    class BarForm : Form {
        readonly FlowLayoutPanel panel;
        readonly System.Windows.Forms.Timer timer;
        const double Faded = 0.6, Solid = 0.95; // שקוף כרגיל, כמעט אטום כשהעכבר עליו
        static readonly Color Back = Color.FromArgb(30, 30, 30), Item = Color.FromArgb(62, 62, 62), Hover = Color.FromArgb(0, 102, 204);
        public BarForm() {
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
            BackColor = Back; Opacity = Faded; TopMost = true;
            panel = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, WrapContents = false,
                                          Padding = new Padding(S(6)), BackColor = Back };
            Controls.Add(panel);
            timer = new System.Windows.Forms.Timer { Interval = 12000 };
            timer.Tick += delegate { timer.Stop(); HideBar(); };
        }
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams {
            get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80 | 0x8; return p; } // NOACTIVATE | TOOLWINDOW | TOPMOST
        }
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
        protected override void WndProc(ref Message m) {
            if (m.Msg == 0x21) { m.Result = (IntPtr)3; return; } // WM_MOUSEACTIVATE -> MA_NOACTIVATE
            base.WndProc(ref m);
        }
        // גופן Rubik שמגיע עם הכלי (רישיון OFL), נטען רק לתהליך הזה בלי התקנה ב-Windows. אם חסר: Segoe UI
        static System.Drawing.Text.PrivateFontCollection fonts;
        static FontFamily family;
        internal static bool HasFont { get { return family != null; } }
        internal static Font BarFont(float size) {
            if (family == null && fontPath != null && File.Exists(fontPath)) {
                try { fonts = new System.Drawing.Text.PrivateFontCollection(); fonts.AddFontFile(fontPath); family = fonts.Families[0]; } catch { }
            }
            return family != null ? new Font(family, size) : new Font("Segoe UI", size);
        }
        Label Add(string text, Color fore, float size, Action click) {
            var lb = new CrispLabel { AutoSize = true, Text = text, ForeColor = fore, BackColor = click != null ? Item : Back,
                                 Font = BarFont(size), UseCompatibleTextRendering = true, Padding = new Padding(S(10), S(6), S(10), S(6)), Margin = new Padding(S(4)),
                                 RightToLeft = RightToLeft.Yes };
            if (click != null) {
                lb.Cursor = Cursors.Hand;
                lb.Click += delegate { click(); };
                lb.MouseEnter += delegate { lb.BackColor = Hover; Opacity = Solid; };
                lb.MouseLeave += delegate { lb.BackColor = Item; Opacity = Faded; };
            }
            panel.Controls.Add(lb);
            return lb;
        }
        public void ShowOptions(List<string> opts, bool auto, bool canAdd, Rectangle full, Rectangle work) {
            panel.SuspendLayout();
            foreach (Control c in panel.Controls) c.Dispose();
            panel.Controls.Clear();
            for (int i = 0; i < opts.Count; i++) {
                int idx = i;
                bool original = auto && i == opts.Count - 1;
                Add((i + 1) + "  " + (original ? "\u201D" + opts[i] + "\u201C" : opts[i]), original ? Color.Silver : Color.White, 12f,
                    delegate { Pick(idx); });
            }
            if (canAdd) Add("+ הוסף למילון", Color.FromArgb(150, 200, 255), 10f, delegate { AddFromBarAsync(); });
            Add("Ctrl+Shift+מספר", Color.Gray, 8.5f, null);
            Add("\u2715", Color.Gray, 10f, delegate { HideBar(); });
            panel.ResumeLayout();
            int w = panel.Padding.Horizontal, h = 0;
            foreach (Control c in panel.Controls) { Size s = c.PreferredSize; w += s.Width + c.Margin.Horizontal; h = Math.Max(h, s.Height + c.Margin.Vertical); }
            Size = new Size(w, h + panel.Padding.Vertical);
            // מעל שורת המשימות, כדי לא להסתיר את הטקסט. בלי שורת משימות בתחתית: בתחתית המסך
            int taskbar = full.Bottom - work.Bottom;
            int y = taskbar > 0 ? work.Bottom + (taskbar - Height) / 2 : full.Bottom - Height - 4;
            y = Math.Max(full.Top, Math.Min(y, full.Bottom - Height));
            Location = new Point(full.Left + (full.Width - Width) / 2, y);
            if (!Visible) Show();
            SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); // מעל שורת המשימות: TOPMOST, NOSIZE|NOMOVE|NOACTIVATE
            timer.Stop(); timer.Start();
        }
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
    static ToolStripMenuItem autoFixItem;
    static ToolStripMenuItem enItem;
    static void SetEn(bool on) {
        enOn = on;
        if (enItem != null) enItem.Checked = on;
        SaveSettings();
    }
    static void SetAutoFix(bool on) {
        autoFixOn = on;
        if (autoFixItem != null) autoFixItem.Checked = on;
        SaveSettings();
    }
    static void SaveSettings() {
        if (settingsPath == null) return;
        try { File.WriteAllText(settingsPath, "notify=" + (notifyOn ? "1" : "0") + Environment.NewLine + "spell=" + (spellOn ? "1" : "0") + Environment.NewLine
            + "autofix=" + (autoFixOn ? "1" : "0") + Environment.NewLine + "en=" + (enOn ? "1" : "0") + Environment.NewLine
            + (updatesOn < 0 ? "" : "updates=" + updatesOn + Environment.NewLine + "lastcheck=" + lastCheck + Environment.NewLine)); } catch { }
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
        UpdateTrayText();
        pauseItem.Text = p ? "הפעל" : "השהה";
    }

    // ---------- עיצוב התפריט והחלונות ----------
    // כל הטקסט מצויר כאן עם החלקה, ובלי RightToLeftLayout. מיקום מימין לשמאל ידני
    static class CardArt {
        internal static readonly Color Hover = Color.FromArgb(230, 240, 251), Quiet = Color.FromArgb(230, 237, 245),
            Off = Color.FromArgb(195, 204, 214), Border = Color.FromArgb(203, 213, 225), Disabled = Color.FromArgb(138, 148, 162);
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
        // false = אין פינות מעוגלות (Windows 10), ואז מציירים מסגרת דקה
        internal static bool RoundCorners(IntPtr h) {
            try { int round = 2; return DwmSetWindowAttribute(h, 33, ref round, 4) == 0; } catch { return false; }
        }
        // AntiAlias ולא AntiAliasGridFit: ההצמדה לפיקסלים מותחת את הרווחים בין המילים, אחרת בכל שורה
        internal static void Smooth(Graphics g) {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias;
        }
        internal static void Ring(Graphics g, Color c, RectangleF r, float rad) {
            using (var pen = new Pen(c, S(2))) using (var p = StatsArt.Round(r, rad)) g.DrawPath(pen, p);
        }
        internal static int TextWidth(string text, Font font) {
            using (var bmp = new Bitmap(1, 1)) using (var g = Graphics.FromImage(bmp))
            using (var sf = new StringFormat(StringFormatFlags.DirectionRightToLeft | StringFormatFlags.NoWrap)) {
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias;
                return (int)Math.Ceiling(g.MeasureString(text, font, PointF.Empty, sf).Width);
            }
        }
    }

    // טקסט מיושר לימין, נשבר לשורות
    class CardLabel : Label {
        public bool PassMouse; // בכותרת: העכבר עובר לחלון, כדי שאפשר יהיה לגרור
        public CardLabel(string text, Font font, Color fore) { Text = text; Font = font; ForeColor = fore; BackColor = Color.White; }
        static StringFormat Format() { return new StringFormat(StringFormatFlags.DirectionRightToLeft); }
        public int HeightFor(int width) {
            using (var bmp = new Bitmap(1, 1)) using (var g = Graphics.FromImage(bmp)) using (var sf = Format()) {
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias;
                return (int)Math.Ceiling(g.MeasureString(Text, Font, width, sf).Height) + 1;
            }
        }
        // מחזיר את הקצה התחתון
        public int Place(int x, int y, int width) { SetBounds(x, y, width, HeightFor(width)); return Bottom; }
        protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); Invalidate(); }
        protected override void OnPaint(PaintEventArgs e) {
            CardArt.Smooth(e.Graphics);
            e.Graphics.Clear(BackColor);
            using (var b = new SolidBrush(ForeColor)) using (var sf = Format()) e.Graphics.DrawString(Text, Font, b, ClientRectangle, sf);
        }
        protected override void WndProc(ref Message m) {
            if (PassMouse && m.Msg == 0x84) { m.Result = (IntPtr)(-1); return; } // WM_NCHITTEST -> HTTRANSPARENT
            base.WndProc(ref m);
        }
    }

    enum Look { Primary, Quiet, Link, Mail, Close }

    class CardButton : Button {
        readonly Look look;
        bool over;
        public CardButton(Look look, string text, Font font) {
            this.look = look; Text = text; Font = font;
            BackColor = look == Look.Close ? StatsArt.Blue : Color.White; // הצבע שמאחורי הפינות המעוגלות
            if (look == Look.Link || look == Look.Mail) { Cursor = Cursors.Hand; AccessibleRole = AccessibleRole.Link; }
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        }
        protected override void OnMouseEnter(EventArgs e) { over = true; base.OnMouseEnter(e); Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { over = false; base.OnMouseLeave(e); Invalidate(); }
        protected override void OnChangeUICues(UICuesEventArgs e) { base.OnChangeUICues(e); Invalidate(); }
        protected override void OnPaint(PaintEventArgs e) {
            var g = e.Graphics;
            CardArt.Smooth(g);
            g.Clear(BackColor);
            var r = new RectangleF(0, 0, Width - 1, Height - 1);
            Color fore = StatsArt.Blue;
            if (look == Look.Primary) {
                StatsArt.Fill(g, !Enabled ? CardArt.Quiet : over ? Color.FromArgb(0, 87, 176) : StatsArt.Blue, r, S(7));
                fore = Enabled ? Color.White : CardArt.Disabled;
            } else if (look == Look.Quiet) {
                StatsArt.Fill(g, over ? CardArt.Border : CardArt.Quiet, r, S(7));
                fore = StatsArt.Ink;
            } else if (look == Look.Link) StatsArt.Fill(g, over ? CardArt.Hover : StatsArt.Tile, r, S(8));
            else if (look == Look.Close) {
                if (over) StatsArt.Fill(g, Color.FromArgb(40, 255, 255, 255), r, S(7));
                fore = StatsArt.HeadSub;
            }
            int align = look == Look.Link || look == Look.Mail ? 0 : 1;
            float side = look == Look.Link ? S(12) : 0;
            var t = new RectangleF(side, 0, Width - 2 * side, Height);
            if (look != Look.Close) StatsArt.Text(g, Text, Font, fore, t, align, look != Look.Mail);
            else using (var pen = new Pen(fore, Math.Max(1f, S(3) / 2f))) { // ✕ מצויר, כי התו לא קיים ב-Rubik
                float cx = Width / 2f, cy = Height / 2f, a = S(5);
                g.DrawLine(pen, cx - a, cy - a, cx + a, cy + a); g.DrawLine(pen, cx - a, cy + a, cx + a, cy - a);
            }
            if (look == Look.Mail && over) using (var pen = new Pen(fore)) g.DrawLine(pen, S(3), Height - S(6), Width - S(3), Height - S(6));
            if (Focused && ShowFocusCues) {
                bool dark = look == Look.Primary || look == Look.Close;
                float d = S(dark ? 3 : 1);
                CardArt.Ring(g, dark ? Color.White : StatsArt.Blue, new RectangleF(d, d, r.Width - 2 * d, r.Height - 2 * d), S(6));
            }
        }
    }

    // חלון בלי מסגרת: כותרת כחולה (גוררים ממנה), ✕, צל ופינות מעוגלות
    class CardForm : Form {
        public readonly int HeadHeight;
        bool rounded;
        readonly List<Font> fonts = new List<Font>();
        public CardForm(string title, string head, string sub, int width) {
            Text = title; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.CenterScreen;
            ShowInTaskbar = false; TopMost = true; DoubleBuffered = true; BackColor = Color.White;
            ClientSize = new Size(width, S(300));
            HeadHeight = S(sub == null ? 56 : 72);
            var x = new CardButton(Look.Close, "\u2715", F(10f));
            x.SetBounds(S(10), S(10), S(32), S(32)); x.TabStop = false; x.AccessibleName = "סגור";
            x.Click += delegate { Close(); };
            Controls.Add(x);
            AddHead(head, 15f, Color.White, S(sub == null ? 13 : 11));
            if (sub != null) AddHead(sub, 9.5f, StatsArt.HeadSub, S(43));
        }
        void AddHead(string text, float size, Color fore, int y) {
            var lb = new CardLabel(text, F(size), fore);
            lb.BackColor = StatsArt.Blue; lb.PassMouse = true;
            lb.Place(S(48), y, ClientSize.Width - S(48) - S(18));
            Controls.Add(lb);
        }
        // גופן שמשתחרר עם החלון
        public Font F(float size) { var f = BarForm.BarFont(size); fonts.Add(f); return f; }
        public Font Own(Font f) { fonts.Add(f); return f; }
        protected override CreateParams CreateParams { get { var cp = base.CreateParams; cp.ClassStyle |= 0x20000; return cp; } } // צל
        protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); rounded = CardArt.RoundCorners(Handle); }
        protected override void OnPaint(PaintEventArgs e) {
            using (var b = new SolidBrush(StatsArt.Blue)) e.Graphics.FillRectangle(b, 0, 0, ClientSize.Width, HeadHeight);
            if (!rounded) using (var pen = new Pen(CardArt.Border)) e.Graphics.DrawRectangle(pen, 0, 0, ClientSize.Width - 1, ClientSize.Height - 1);
            base.OnPaint(e);
        }
        protected override void OnMouseDown(MouseEventArgs e) {
            base.OnMouseDown(e);
            if (e.Button == MouseButtons.Left && e.Y < HeadHeight) { ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero); }
        }
        protected override void Dispose(bool disposing) {
            base.Dispose(disposing);
            if (disposing) { foreach (Font f in fonts) f.Dispose(); fonts.Clear(); }
        }
        [DllImport("user32.dll")] static extern bool ReleaseCapture();
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
    }

    // תפריט המגש: שורות גבוהות, ובפריטי הפעלה/כיבוי מתג משמאל. מצב המתג הוא Checked, כך שקורא מסך ממשיך לקבל אותו
    class TrayMenu : ContextMenuStrip {
        internal const string Toggle = "toggle"; // ה-Tag של פריט עם מתג
        internal bool Rounded;
        public TrayMenu() {
            ShowImageMargin = false; ShowCheckMargin = false; BackColor = Color.White;
            Renderer = new TrayRenderer();
        }
        protected override Padding DefaultPadding { get { return new Padding(0, S(6), 0, S(6)); } }
        protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); Rounded = CardArt.RoundCorners(Handle); }
        internal static Font ItemFont(ToolStripItem item) {
            Font f = BarForm.BarFont(10f);
            if (item.Font == null || !item.Font.Bold) return f;
            using (f) return new Font(f, FontStyle.Bold);
        }
        static int RowHeight(ToolStripItem item) { return S(item is ToolStripSeparator ? 11 : 34); }
        // הרוחב לפי הטקסט הארוך ביותר (וגם המתג לידו)
        int RowWidth() {
            int w = S(260);
            foreach (ToolStripItem item in Items) {
                if (!item.Available || item is ToolStripSeparator) continue;
                using (var f = ItemFont(item))
                    w = Math.Max(w, CardArt.TextWidth(item.Text, f) + S(36) + (Toggle.Equals(item.Tag) ? S(48) : 0) + S(4));
            }
            return w;
        }
        public override Size GetPreferredSize(Size proposedSize) {
            int h = DefaultPadding.Vertical;
            foreach (ToolStripItem item in Items) if (item.Available) h += RowHeight(item);
            return new Size(RowWidth(), h);
        }
        protected override void OnItemAdded(ToolStripItemEventArgs e) {
            e.Item.AutoSize = false; e.Item.Margin = Padding.Empty;
            base.OnItemAdded(e);
        }
        protected override void OnLayout(LayoutEventArgs e) {
            int w = RowWidth();
            SuspendLayout();
            foreach (ToolStripItem item in Items) {
                var s = new Size(w, RowHeight(item));
                if (item.Size != s) item.Size = s;
            }
            ResumeLayout(false);
            base.OnLayout(e);
        }
    }

    class TrayRenderer : ToolStripRenderer {
        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e) { e.Graphics.Clear(Color.White); }
        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e) {
            var menu = e.ToolStrip as TrayMenu;
            if (menu != null && menu.Rounded) return;
            using (var pen = new Pen(CardArt.Border)) e.Graphics.DrawRectangle(pen, 0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1);
        }
        protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e) { } // במקום ✓ יש מתג
        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e) {
            if (!e.Item.Selected || !e.Item.Enabled) return;
            CardArt.Smooth(e.Graphics);
            StatsArt.Fill(e.Graphics, CardArt.Hover, new RectangleF(S(6), 0, e.Item.Width - S(12), e.Item.Height), S(6));
        }
        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e) {
            var g = e.Graphics;
            var item = e.Item as ToolStripMenuItem;
            if (item == null) return;
            CardArt.Smooth(g);
            bool toggle = TrayMenu.Toggle.Equals(item.Tag);
            Color c = !item.Enabled ? CardArt.Disabled : item.Selected ? StatsArt.Blue : StatsArt.Ink;
            float left = S(18) + (toggle ? S(44) : 0);
            using (var f = TrayMenu.ItemFont(item))
                StatsArt.Text(g, e.Text, f, c, new RectangleF(left, 0, item.Width - S(18) - left, item.Height), 0, true);
            if (!toggle) return;
            // כבוי: אפור והעיגול מימין. פעיל: כחול והעיגול משמאל
            var track = new RectangleF(S(18), (item.Height - S(18)) / 2, S(32), S(18));
            StatsArt.Fill(g, item.Checked && item.Enabled ? StatsArt.Blue : CardArt.Off, track, S(9));
            float x = item.Checked ? track.X + S(3) : track.Right - S(3) - S(12);
            using (var b = new SolidBrush(Color.White)) g.FillEllipse(b, x, track.Y + S(3), S(12), S(12));
        }
        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e) {
            using (var pen = new Pen(StatsArt.Track, Math.Max(1, S(1))))
                e.Graphics.DrawLine(pen, S(16), e.Item.Height / 2, e.Item.Width - S(16), e.Item.Height / 2);
        }
    }

    // ---------- בדיקת עדכונים (רק אם המשתמש הסכים) ----------
    // פעם בשבוע: בקשה אחת ל-GitHub על הגרסה האחרונה שפורסמה. שום דבר ממה שמקלידים לא נשלח
    const string Repo = "AH-smart-tools/HebFix";
    static string appVersion;
    static int updatesOn = -1; // -1 = המשתמש עוד לא נשאל
    static long lastCheck;
    static ToolStripMenuItem updatesItem, installItem;
    static System.Windows.Forms.Timer updTimer;
    static UpdateInfo upd;
    static bool updBusy, updBalloon;

    public class UpdateInfo { public string Version, Url, Sha256; }
    static bool TryVer(string s, out Version v) {
        v = null;
        if (s == null) return false;
        int dash = s.IndexOf('-'); if (dash >= 0) s = s.Substring(0, dash);
        var parts = new List<string>(s.Trim().TrimStart('v').Split('.'));
        while (parts.Count < 3) parts.Add("0");
        return Version.TryParse(string.Join(".", parts), out v);
    }
    // קורא את התשובה של GitHub (releases/latest). null = אין גרסה חדשה יותר. Url ריק = אין קובץ עם טביעת אצבע. עדיף HebFix-update-*.zip (ספירת עדכונים בנפרד מהתקנות)
    public static UpdateInfo ParseRelease(string json, string current) {
        Version cur, rel;
        var t = Regex.Match(json, "\"tag_name\"\\s*:\\s*\"(v?[0-9.]+)\"");
        if (!t.Success || !TryVer(current, out cur) || !TryVer(t.Groups[1].Value, out rel) || rel <= cur) return null;
        var u = new UpdateInfo(); u.Version = t.Groups[1].Value.TrimStart('v');
        Match a = null;
        foreach (Match m in Regex.Matches(json, "\"digest\"\\s*:\\s*\"sha256:([0-9a-f]{64})\"[^{}]*?\"browser_download_url\"\\s*:\\s*\"(https://github\\.com/"
            + Regex.Escape(Repo) + "/releases/download/[^\"]+\\.zip)\"")) {
            string url = m.Groups[2].Value;
            if (url.Substring(url.LastIndexOf('/') + 1).StartsWith("HebFix-update-", StringComparison.Ordinal)) { a = m; break; }
            if (a == null) a = m;
        }
        if (a != null) { u.Sha256 = a.Groups[1].Value; u.Url = a.Groups[2].Value; }
        return u;
    }
    static string shownVersion;
    // ---------- רשימת המילים שלא יתוקנו (ignore-words.txt) ----------
    static void RemoveFromIgnoreFile(List<string> removed) {
        // כותבים מחדש מהקובץ עצמו, לא מהזיכרון: מילים שנוספו רק לסשן הנוכחי (Backspace אחרי תיקון) לא נשמרות לקובץ
        if (ignorePath == null || !File.Exists(ignorePath)) return;
        try {
            var keep = new List<string>();
            foreach (var line in File.ReadAllLines(ignorePath)) { var w = line.Trim(); if (w.Length > 0 && !removed.Contains(w)) keep.Add(w); }
            File.WriteAllLines(ignorePath, keep.ToArray());
        } catch { }
    }

    // ---------- המילון שלי (my-words.txt) ----------
    static string myPath;
    static Form myForm;
    const string NotSavedMsg = "המילה נוספה, אבל לא הצלחתי לשמור אותה לקובץ. היא תישכח ביציאה מ-HebFix";

    // אותיות עבריות, אפשר עם גרש (ג'ק). בלי גרשיים: המקש שלהם מסיים מילה, ולכן הכלי לא רואה אותם בתוך מילה
    // מחזיר את המילה כמו שתישמר, או null אם היא לא מתאימה
    static string CleanWord(string text) {
        if (text == null) return null;
        string w = text.Replace("\u200E", "").Replace("\u200F", "").Trim().Replace('\u05F3', '\'').Replace('\u2019', '\'');
        int n = 0;
        for (int i = 0; i < w.Length; i++) {
            if (IsHebLetter(w[i])) n++;
            else if (w[i] != '\'' || i == 0 || w[i - 1] == '\'') return null;
        }
        return n >= 2 && n <= 30 ? w : null;
    }
    static void LoadMyWords(string path) {
        myPath = path;
        var d = new HashSet<string>();
        try {
            if (File.Exists(path)) foreach (var line in File.ReadAllLines(path, Encoding.UTF8)) { string w = CleanWord(line); if (w != null) d.Add(w); }
        } catch { }
        myWords = d;
    }
    // כמו ברשימת ההתעלמות: משנים את תוכן הקובץ עצמו, כך ששגיאת קריאה לא מוחקת מילים. false = לא נשמר
    static bool SaveMyWords(string added, List<string> removed) {
        if (myPath == null) return true;
        try {
            var keep = new List<string>();
            if (File.Exists(myPath)) foreach (var line in File.ReadAllLines(myPath, Encoding.UTF8)) {
                string w = line.Trim();
                if (w.Length > 0 && (removed == null || !removed.Contains(CleanWord(w)))) keep.Add(w);
            }
            if (added != null) keep.Add(added);
            File.WriteAllLines(myPath, keep.ToArray());
            return true;
        } catch { return false; }
    }
    // מחזיר null אם המילה נוספה, או הסבר למה לא. saved = false: נוספה רק בזיכרון
    static string AddMyWord(string text, out bool saved) {
        saved = true;
        string w = CleanWord(text);
        if (w == null) return "מילה אחת, 2 עד 30 אותיות בעברית (אפשר גרש, לא גרשיים)";
        if (myWords.Contains(w)) return "המילה כבר במילון";
        var d = new HashSet<string>(myWords); d.Add(w); myWords = d;
        saved = SaveMyWords(w, null);
        // אם ביטלו לה פעם תיקון, היא ברשימת ההתעלמות (כמילה, או כמקשים באנגלית) ולא הייתה מוצעת ולא מומרת
        var eng = new StringBuilder();
        foreach (char c in w) eng.Append(HebToEng(c));
        var keys = new List<string> { w, eng.ToString(), eng.ToString().ToUpperInvariant() };
        bool ignored = false;
        foreach (string k in keys) if (ignore.Remove(k)) ignored = true;
        if (ignored) RemoveFromIgnoreFile(keys);
        return null;
    }
    static bool RemoveMyWords(List<string> removed) {
        var d = new HashSet<string>(myWords);
        foreach (string w in removed) d.Remove(w);
        myWords = d;
        return SaveMyWords(null, removed);
    }
    // רשימה עם רמז "אין מילים" (כשהיא ריקה). הציור שלנו: בחירה מעוגלת, וכל מילה בכיוון שלה
    static ListBox AddWordList(CardForm f, string emptyText, out CardLabel empty) {
        var hint = new CardLabel(emptyText, f.F(10f), StatsArt.Gray);
        hint.BackColor = StatsArt.Tile; empty = hint;
        var list = new ListBox();
        list.SelectionMode = SelectionMode.MultiExtended; list.IntegralHeight = false;
        list.BorderStyle = BorderStyle.None; list.BackColor = StatsArt.Tile; list.RightToLeft = RightToLeft.Yes;
        list.DrawMode = DrawMode.OwnerDrawFixed; list.ItemHeight = S(30);
        Font font = f.F(10f);
        list.DrawItem += delegate(object sender, DrawItemEventArgs e) {
            var g = e.Graphics;
            using (var b = new SolidBrush(StatsArt.Tile)) g.FillRectangle(b, e.Bounds);
            if (e.Index < 0 || e.Index >= list.Items.Count) return;
            CardArt.Smooth(g);
            var r = new RectangleF(e.Bounds.X, e.Bounds.Y + 1, e.Bounds.Width - 1, e.Bounds.Height - 2);
            bool sel = (e.State & DrawItemState.Selected) != 0;
            if (sel) StatsArt.Fill(g, StatsArt.Blue, r, S(6));
            string word = (string)list.Items[e.Index];
            bool heb = false;
            foreach (char c in word) if (IsHebLetter(c)) { heb = true; break; }
            StatsArt.Text(g, word, font, sel ? Color.White : StatsArt.Ink, new RectangleF(r.X + S(8), r.Y, r.Width - S(16), r.Height), 0, heb);
            if ((e.State & DrawItemState.Focus) != 0 && (e.State & DrawItemState.NoFocusRect) == 0)
                CardArt.Ring(g, sel ? Color.White : StatsArt.Blue, new RectangleF(r.X + S(2), r.Y + S(2), r.Width - S(4), r.Height - S(4)), S(5));
        };
        f.Controls.Add(hint); f.Controls.Add(list);
        return list;
    }
    static void PlaceWordList(ListBox list, Label empty, Rectangle tile) {
        empty.SetBounds(tile.X + S(8), tile.Y + S(6), tile.Width - S(16), Math.Min(S(24), Math.Max(0, tile.Height - S(8))));
        int top = list.Items.Count == 0 ? empty.Bottom : tile.Y + S(6);
        list.SetBounds(tile.X + S(6), top, tile.Width - S(12), Math.Max(0, tile.Bottom - S(6) - top));
    }
    static void FillWordList(ListBox list, Label empty, HashSet<string> source) {
        var words = new List<string>(source);
        words.Sort(StringComparer.OrdinalIgnoreCase);
        list.BeginUpdate();
        list.Items.Clear();
        foreach (string w in words) list.Items.Add(w);
        list.EndUpdate();
        empty.Visible = words.Count == 0;
    }
    static List<string> SelectedWords(ListBox list) {
        var sel = new List<string>();
        foreach (object o in list.SelectedItems) sel.Add((string)o);
        return sel;
    }
    static void ShowMyWords() {
        if (myForm != null && !myForm.IsDisposed) { myForm.Activate(); return; }
        var f = new CardForm("המילון שלי", "המילון שלי", null, S(340));
        myForm = f;
        // במסך נמוך או בהגדלה גבוהה החלון מתקצר (הרשימות קטנות), כדי שהכפתורים לא ייצאו מהמסך
        f.ClientSize = new Size(S(340), Math.Min(S(560), Screen.FromPoint(Cursor.Position).WorkingArea.Height - S(40)));

        var info = new CardLabel("מילים שהוספת: HebFix לא יתקן אותן, ויתקן אליהן טעויות הקלדה.", f.F(10f), StatsArt.Ink);
        var box = new TextBox(); box.MaxLength = 40; box.BorderStyle = BorderStyle.None; box.RightToLeft = RightToLeft.Yes;
        box.Font = f.Own(new Font("Segoe UI", 10.5f)); // תיבת הקלט של Windows לא מציירת בגופן שנטען רק לתהליך
        var add = new CardButton(Look.Primary, "הוסף", f.F(10f));
        var msg = new CardLabel("", f.F(9.5f), Color.Firebrick); msg.Visible = false;
        var skippedInfo = new CardLabel("מילים שביטלת להן תיקון: HebFix לא יתקן אותן שוב. הסרה מהרשימה תחזיר את התיקון.", f.F(10f), StatsArt.Ink);
        var remove = new CardButton(Look.Primary, "הסר", f.F(10f)); remove.Enabled = false;
        var close = new CardButton(Look.Quiet, "סגור", f.F(10f));
        // סדר ההוספה הוא גם סדר המעבר ב-Tab
        f.Controls.Add(info); f.Controls.Add(box); f.Controls.Add(add); f.Controls.Add(msg);
        CardLabel empty, skippedEmpty;
        var list = AddWordList(f, "אין מילים במילון", out empty);
        f.Controls.Add(skippedInfo);
        var skipped = AddWordList(f, "אין מילים ברשימה", out skippedEmpty);
        f.Controls.Add(remove); f.Controls.Add(close);

        Rectangle frame = Rectangle.Empty, tile = Rectangle.Empty, skippedTile = Rectangle.Empty;
        // שתי הרשימות מתחלקות שווה בשווה בגובה שנשאר
        Action place = delegate {
            int pad = S(20), w = f.ClientSize.Width, cw = w - 2 * pad;
            int y = info.Place(pad, f.HeadHeight + S(14), cw) + S(10);
            add.SetBounds(pad, y, S(65), S(34));
            frame = new Rectangle(add.Right + S(8), y, w - pad - add.Right - S(8), S(34));
            box.SetBounds(frame.X + S(8), frame.Y + (frame.Height - box.Height) / 2, frame.Width - S(16), box.Height);
            y = frame.Bottom;
            msg.Visible = msg.Text.Length > 0;
            if (msg.Text.Length > 0) y = msg.Place(pad, y + S(4), cw);
            y += S(10);
            int by = f.ClientSize.Height - S(16) - S(32), skippedH = skippedInfo.HeightFor(cw);
            int th = Math.Max(S(12), (by - y - skippedH - S(36)) / 2);
            tile = new Rectangle(pad, y, cw, th);
            skippedInfo.SetBounds(pad, tile.Bottom + S(14), cw, skippedH);
            skippedTile = new Rectangle(pad, skippedInfo.Bottom + S(8), cw, th);
            PlaceWordList(list, empty, tile); PlaceWordList(skipped, skippedEmpty, skippedTile);
            remove.SetBounds(w - pad - S(62), by, S(62), S(32));
            close.SetBounds(remove.Left - S(6) - S(62), by, S(62), S(32));
            f.Invalidate();
        };
        f.Paint += delegate(object sender, PaintEventArgs e) {
            CardArt.Smooth(e.Graphics);
            StatsArt.Fill(e.Graphics, StatsArt.Tile, tile, S(8));
            StatsArt.Fill(e.Graphics, Color.White, frame, S(7));
            using (var pen = new Pen(box.Focused ? StatsArt.Blue : CardArt.Border, Math.Max(1, S(1))))
            using (var p = StatsArt.Round(frame, S(7))) e.Graphics.DrawPath(pen, p);
            StatsArt.Fill(e.Graphics, StatsArt.Tile, skippedTile, S(8));
        };
        f.MouseDown += delegate(object sender, MouseEventArgs e) { if (frame.Contains(e.Location)) box.Focus(); };
        box.GotFocus += delegate { f.Invalidate(frame); };
        box.LostFocus += delegate { f.Invalidate(frame); };
        msg.TextChanged += delegate { place(); };

        Action fill = delegate {
            FillWordList(list, empty, myWords);
            FillWordList(skipped, skippedEmpty, ignore);
            remove.Enabled = false;
            place();
        };
        // בחירה ברשימה אחת מבטלת את הבחירה בשנייה, כדי שתמיד יהיה ברור מה "הסר" ימחק
        bool clearing = false; // ClearSelected מפעיל את אותו אירוע ברשימה השנייה
        EventHandler selected = delegate(object sender, EventArgs e) {
            if (clearing) return;
            var from = (ListBox)sender;
            if (from.SelectedItems.Count > 0) { clearing = true; (from == list ? skipped : list).ClearSelected(); clearing = false; }
            remove.Enabled = list.SelectedItems.Count > 0 || skipped.SelectedItems.Count > 0;
        };
        list.SelectedIndexChanged += selected;
        skipped.SelectedIndexChanged += selected;
        box.TextChanged += delegate { if (box.Text.Length > 0) msg.Text = ""; };
        add.Click += delegate {
            bool saved;
            string err = AddMyWord(box.Text, out saved);
            if (err == null) { box.Clear(); msg.Text = saved ? "" : NotSavedMsg; fill(); }
            else msg.Text = err;
            box.Focus();
        };
        remove.Click += delegate {
            var mine = SelectedWords(list);
            var back = SelectedWords(skipped);
            if (mine.Count == 0 && back.Count == 0) return;
            msg.Text = "";
            if (mine.Count > 0 && !RemoveMyWords(mine)) msg.Text = "לא הצלחתי לשמור את הקובץ. המילה תחזור בהפעלה הבאה";
            if (back.Count > 0) {
                foreach (string w in back) ignore.Remove(w);
                RemoveFromIgnoreFile(back);
            }
            fill();
        };
        close.Click += delegate { f.Close(); };
        f.AcceptButton = add; // Enter מוסיף
        f.CancelButton = close;
        fill();
        f.Shown += delegate { box.Focus(); };
        try { f.ShowDialog(); } finally { f.Dispose(); myForm = null; }
    }

    // ---------- אודות ----------
    const string ContactEmail = "smartools@outlook.co.il";
    static Form aboutForm;

    static void OpenLink(string url) {
        try { Process.Start(url); } catch { }
    }
    static void ShowAbout() {
        if (aboutForm != null && !aboutForm.IsDisposed) { aboutForm.Activate(); return; }
        var f = new CardForm("אודות HebFix", "HebFix", "גרסה " + shownVersion, S(340));
        aboutForm = f;
        int pad = S(20), w = S(340), cw = w - 2 * pad;

        var info = new CardLabel("תיקון עברית שהוקלדה באנגלית (ולהפך) ותיקון כתיב. הכל רץ על המחשב שלך.", f.F(10f), StatsArt.Ink);
        int y = info.Place(pad, f.HeadHeight + S(16), cw) + S(7);
        f.Controls.Add(info);
        string page = "https://github.com/" + Repo;
        string[] names = { "אתר הכלי", "קוד המקור", "דיווח על בעיה או הצעה" };
        string[] urls = { "https://ah-smart-tools.github.io/HebFix/", page, page + "/issues" };
        for (int i = 0; i < names.Length; i++) {
            string url = urls[i];
            var link = new CardButton(Look.Link, names[i], f.F(10f));
            link.SetBounds(pad, y + S(7), cw, S(34)); y = link.Bottom;
            link.Click += delegate { OpenLink(url); };
            f.Controls.Add(link);
        }
        var contact = new CardLabel("פיתוח: smart tools", f.F(10f), StatsArt.Ink);
        y = contact.Place(pad, y + S(16), cw) + S(6);
        f.Controls.Add(contact);
        var mail = new CardButton(Look.Mail, ContactEmail, f.F(10f));
        int mw = CardArt.TextWidth(ContactEmail, mail.Font) + S(8);
        mail.SetBounds(w - pad - mw, y, mw, S(32));
        mail.Click += delegate { OpenLink("mailto:" + ContactEmail + "?subject=HebFix"); };
        var copy = new CardButton(Look.Quiet, "העתק כתובת", f.F(10f));
        copy.SetBounds(pad, y, CardArt.TextWidth(copy.Text, copy.Font) + S(32), S(32));
        f.Controls.Add(mail); f.Controls.Add(copy);
        var license = new CardLabel("קוד פתוח ברישיון MIT, מאת AH-smart-tools.", f.F(9.5f), StatsArt.Gray);
        y = license.Place(pad, copy.Bottom + S(14), cw) + S(14);
        f.Controls.Add(license);
        var close = new CardButton(Look.Primary, "סגור", f.F(10f));
        close.SetBounds(w - pad - S(62), y, S(62), S(32));
        f.Controls.Add(close);
        f.ClientSize = new Size(w, close.Bottom + S(18));

        copy.Click += delegate {
            // "הועתק" רק אם באמת הועתק (הלוח יכול להיות תפוס בתוכנה אחרת)
            try { Clipboard.SetText(ContactEmail); copy.Text = "הועתק"; } catch { copy.Text = "העתק כתובת"; }
        };
        close.Click += delegate { f.Close(); };
        f.AcceptButton = close;
        f.CancelButton = close;
        f.Shown += delegate { close.Focus(); }; // Enter סוגר, ולא פותח את הקישור הראשון
        try { f.ShowDialog(); } finally { f.Dispose(); aboutForm = null; }
    }
    static void SetUpdates(bool on) {
        updatesOn = on ? 1 : 0;
        if (updatesItem != null) updatesItem.Checked = on;
        if (on) lastCheck = 0;
        SaveSettings();
        if (on) CheckForUpdate();
    }
    static void CheckForUpdate() { CheckForUpdate(false); }
    // manual = לחיצה על "בדוק עדכונים עכשיו": נחשב כהסכמה, בודק מיד, וגם מדווח כשאין עדכון או כשנכשל
    static void CheckForUpdate(bool manual) {
        if (updBusy || appVersion == null) return;
        if (!manual) {
            if (updatesOn != 1) return;
            if (DateTime.UtcNow.Ticks - lastCheck < TimeSpan.TicksPerHour * 160) return; // כמעט שבוע, כדי שלא תידחה ביום בכל פעם
        }
        lastCheck = DateTime.UtcNow.Ticks; SaveSettings(); // גם אם נכשל: הניסיון הבא בעוד שבוע
        updBusy = true;
        string cur = appVersion;
        Task.Run(() => {
            UpdateInfo u = null; bool failed = false;
            try {
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                var r = (HttpWebRequest)WebRequest.Create("https://api.github.com/repos/" + Repo + "/releases/latest");
                r.UserAgent = "HebFix"; r.Accept = "application/vnd.github+json"; r.Timeout = 20000;
                using (var resp = r.GetResponse()) using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    u = ParseRelease(sr.ReadToEnd(), cur);
            } catch { failed = true; }
            ui.BeginInvoke(new Action(() => {
                updBusy = false;
                if (u == null) {
                    if (manual) MessageBox.Show(failed ? "לא הצלחתי לבדוק עדכונים עכשיו. בדוק חיבור לאינטרנט ונסה שוב." : "אתה בגרסה האחרונה (" + cur + ").",
                        "HebFix", MessageBoxButtons.OK, MessageBoxIcon.Information, MessageBoxDefaultButton.Button1, MessageBoxOptions.RtlReading | MessageBoxOptions.RightAlign);
                    return;
                }
                upd = u;
                installItem.Text = "התקן עדכון לגרסה " + u.Version;
                installItem.Visible = true;
                updBalloon = true;
                if (manual) { InstallUpdate(); return; }
                tray.ShowBalloonTip(10000, "HebFix", "גרסה " + u.Version + " זמינה. לחיצה כאן מתקינה אותה.", ToolTipIcon.Info);
            }));
        });
    }
    static void InstallUpdate() {
        if (upd == null || updBusy) return;
        if (upd.Url == null) { Process.Start("https://github.com/" + Repo + "/releases/latest"); return; }
        if (MessageBox.Show("להתקין את HebFix " + upd.Version + "?\nהכלי ייסגר לרגע ויעלה מחדש.", "HebFix", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
        updBusy = true;
        UpdateInfo u = upd;
        Task.Run(() => {
            string err = null;
            try {
                string dir = Path.Combine(Path.GetTempPath(), "HebFix-update-" + u.Version);
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
                Directory.CreateDirectory(dir);
                string zip = Path.Combine(dir, "HebFix.zip");
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                using (var wc = new WebClient()) { wc.Headers.Add("User-Agent", "HebFix"); wc.DownloadFile(u.Url, zip); }
                string got;
                using (var h = System.Security.Cryptography.SHA256.Create()) using (var f = File.OpenRead(zip))
                    got = BitConverter.ToString(h.ComputeHash(f)).Replace("-", "").ToLowerInvariant();
                if (got != u.Sha256) err = "הקובץ שהורד לא זהה לקובץ שפורסם, ולכן העדכון לא הותקן.";
                else {
                    // פריסה והתקנה בתהליך נפרד. install.ps1 סוגר את הגרסה הזו ומפעיל את החדשה
                    string q = dir.Replace("'", "''");
                    string cmd = "trap { Add-Type -AssemblyName System.Windows.Forms; [void][Windows.Forms.MessageBox]::Show('העדכון נכשל: ' + $_, 'HebFix'); break }; "
                        + "$ErrorActionPreference = 'Stop'; Expand-Archive -LiteralPath '" + q + "\\HebFix.zip' -DestinationPath '" + q + "\\x' -Force; & '" + q + "\\x\\HebFix\\install.ps1'";
                    var psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                        "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"" + cmd + "\"");
                    psi.UseShellExecute = false; psi.CreateNoWindow = true;
                    Process.Start(psi);
                }
            } catch (Exception ex) { err = "העדכון נכשל: " + ex.Message; }
            ui.BeginInvoke(new Action(() => { updBusy = false; if (err != null) MessageBox.Show(err, "HebFix"); }));
        });
    }

    // ---------- הפעלה עם Windows (רק לפי בחירת המשתמש) ----------
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    static string runCmd;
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
            LoadMyWords(Path.Combine(dir, "my-words.txt"));
            LoadFreq(Path.Combine(dir, "he-freq.txt"));
            LoadStats(Path.Combine(dir, "stats.txt"));
            fontPath = Path.Combine(dir, "Rubik-Medium.ttf");
            string pairsPath = Path.Combine(dir, "he-pairs.txt.gz");
            Task.Run(() => { try { LoadPairs(pairsPath); } catch { } }); // ברקע, כדי לא לעכב את ההפעלה. עד שנטען: בלי צמדים
            settingsPath = Path.Combine(dir, "settings.txt");
            if (File.Exists(settingsPath)) foreach (var line in File.ReadAllLines(settingsPath)) {
                // כבויים רק אם המשתמש כיבה
                if (line.Trim() == "notify=0") notifyOn = false;
                if (line.Trim() == "spell=0") spellOn = false;
                if (line.Trim() == "autofix=0") autoFixOn = false;
                if (line.Trim() == "en=0") enOn = false;
                if (line.Trim() == "updates=0") updatesOn = 0;
                if (line.Trim() == "updates=1") updatesOn = 1;
                if (line.StartsWith("lastcheck=")) long.TryParse(line.Substring(10).Trim(), out lastCheck);
            }
        }
    }

    // ---------- טקסט חד ----------
    // התהליך מסמן את עצמו כמודע ל-DPI, כדי ש-Windows לא ימתח את החלונות שלו (מתיחה = טקסט מטושטש במסכים עם הגדלה)
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    static float dpiScale = 1f;
    static int S(int px) { return (int)Math.Round(px * dpiScale); }
    // החלונות השקופים לא תומכים ב-ClearType: החלקת קצוות רגילה (אפור) נראית חדה ונקייה
    class CrispLabel : Label {
        protected override void OnPaint(PaintEventArgs e) {
            e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            base.OnPaint(e);
        }
    }

    public static void Run(string dir, int minL, bool rev, string[] excl) { Run(dir, minL, rev, excl, null); }
    public static void Run(string dir, int minL, bool rev, string[] excl, string version) {
        shownVersion = version != null && version.IndexOf("__") < 0 ? version : "פיתוח";
        Version vv; if (TryVer(version, out vv) && version.IndexOf('-') < 0) appVersion = version; // בלי מספר גרסה (הרצה מהקוד, גרסת פיתוח): בלי בדיקת עדכונים
        try { SetProcessDPIAware(); using (var g = Graphics.FromHwnd(IntPtr.Zero)) dpiScale = g.DpiX / 96f; } catch { }
        bool created;
        using (var mutex = new Mutex(true, "Local\\HebFix_SingleInstance", out created)) {
            if (!created) { MessageBox.Show("HebFix כבר פועל.", "HebFix"); return; }
            if (!Spell.Init()) { MessageBox.Show("לא נמצא בודק איות לעברית או לאנגלית ב-Windows.", "HebFix"); return; }
            Configure(minL, rev, excl, dir);
            LoadLayouts();

            ui = new Control(); ui.CreateControl(); // מתקין SynchronizationContext של WinForms, ומשמש להצגת ההודעה

            var menu = new TrayMenu();
            menu.RightToLeft = RightToLeft.Yes; // בלי זה סדר המילים מתהפך בפריט שמשלב אנגלית (כמה HebFix תיקן לי)
            pauseItem = new ToolStripMenuItem("השהה", null, delegate { SetPaused(!paused); });
            menu.Items.Add(pauseItem);
            menu.Items.Add(new ToolStripSeparator());
            runCmd = "\"" + Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe") + "\" -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File \"" + Path.Combine(dir, "HebFix.ps1") + "\"";
            autoItem = new ToolStripMenuItem("הפעל עם Windows", null, delegate { SetAutoStart(!autoItem.Checked); });
            autoItem.Checked = AutoStartEnabled();
            menu.Items.Add(autoItem);
            notifyItem = new ToolStripMenuItem("הודעה על תיקון", null, delegate { SetNotify(!notifyOn); });
            notifyItem.Checked = notifyOn;
            menu.Items.Add(notifyItem);
            spellItem = new ToolStripMenuItem("תיקון כתיב", null, delegate { SetSpell(!spellOn); });
            spellItem.Checked = spellOn;
            menu.Items.Add(spellItem);
            autoFixItem = new ToolStripMenuItem("תיקון כתיב אוטומטי (כבוי: רק הצעות)", null, delegate { SetAutoFix(!autoFixOn); });
            autoFixItem.Checked = autoFixOn;
            menu.Items.Add(autoFixItem);
            enItem = new ToolStripMenuItem("תיקון כתיב ודקדוק באנגלית", null, delegate { SetEn(!enOn); });
            enItem.Checked = enOn;
            menu.Items.Add(enItem);
            updatesItem = new ToolStripMenuItem("בדיקת עדכונים פעם בשבוע", null, delegate { SetUpdates(updatesOn != 1); });
            updatesItem.Checked = updatesOn == 1;
            if (appVersion != null) menu.Items.Add(updatesItem);
            foreach (var item in new[] { autoItem, notifyItem, spellItem, autoFixItem, enItem, updatesItem }) item.Tag = TrayMenu.Toggle;
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("המילון שלי...", null, delegate { ShowMyWords(); }));
            if (appVersion != null) menu.Items.Add(new ToolStripMenuItem("בדוק עדכונים עכשיו", null, delegate { CheckForUpdate(true); }));
            installItem = new ToolStripMenuItem("התקן עדכון", null, delegate { InstallUpdate(); });
            installItem.Font = new Font(installItem.Font, FontStyle.Bold);
            installItem.Visible = false;
            menu.Items.Insert(0, installItem);
            menu.Items.Add(new ToolStripMenuItem("כמה HebFix תיקן לי", null, delegate { ShowStats(); }));
            menu.Items.Add(new ToolStripMenuItem("אודות", null, delegate { ShowAbout(); }));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("יציאה", null, delegate { Application.ExitThread(); }));
            tray = new NotifyIcon(); tray.ContextMenuStrip = menu; tray.Visible = true;
            tray.DoubleClick += delegate { SetPaused(!paused); };
            tray.BalloonTipClicked += delegate { if (updBalloon) InstallUpdate(); else if (statsBalloon) ShowStats(); };
            tray.BalloonTipClosed += delegate { updBalloon = false; statsBalloon = false; };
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
            if (appVersion != null && updatesOn < 0)
                SetUpdates(MessageBox.Show("לבדוק פעם בשבוע אם יצאה גרסה חדשה של HebFix?\n\nנשלחת רק שאלה ל-GitHub על מספר הגרסה האחרונה. שום דבר ממה שמקלידים לא נשלח.\nאפשר לשנות את זה בכל רגע בתפריט של האייקון ליד השעון.",
                    "HebFix", MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes);
            updTimer = new System.Windows.Forms.Timer(); updTimer.Interval = 90000;
            updTimer.Tick += delegate { updTimer.Interval = 3600000; CheckForUpdate(); };
            if (appVersion != null) updTimer.Start();
            tray.ShowBalloonTip(3000, "HebFix", autoItem.Checked
                ? "פועל. Ctrl+Shift+Space להמרה ידנית."
                : "פועל. להפעלה אוטומטית עם Windows: לחיצה ימנית על האייקון.", ToolTipIcon.Info);
            var statsTimer = new System.Windows.Forms.Timer(); statsTimer.Interval = 60000; // שמירת המונה פעם בדקה, רק אם השתנה
            statsTimer.Tick += delegate { SaveStats(); };
            statsTimer.Start();
            Application.Run();
            statsTimer.Stop(); SaveStats();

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
        SpellResult sr;
        string r = DecidePlain(KeysToEng(k), KeysToHeb(k), false, LetterCount(k), null, null, " ", out sr);
        return r == null ? "-" : (sr != null ? "spell:" : "") + r;
    }
    // ההצעות לחלון, מהסבירה ביותר, מופרדות בפסיק ("-" אם אין)
    public static string SimulateOptions(string typed) { return SimulateOptions(typed, null); }
    // אותו דבר אחרי מילה קודמת (prev), שמשפיעה על הסדר לפי צמדי המילים
    public static string SimulateOptions(string typed, string prev) {
        if (!Spell.Init()) return "NO SPELL";
        SpellResult sr = SpellCheck(typed, prev, null, " ");
        return sr == null || sr.Options.Count == 0 ? "-" : string.Join(",", sr.Options);
    }
    // עם/אם: שתי מילים ותו הסיום אחרי השנייה. מחזיר את שתיהן אחרי התיקון, או "-"
    public static string SimulatePair(string prev, string cur, string term) {
        string r = SimulateTriple(null, prev, cur, term);
        return r.StartsWith("?") ? "-" : r;
    }
    // כמו SimulatePair, עם עוד מילה לפני (pp). הצעה בלי תיקון מוחזרת כ-"?הצעה"
    public static string SimulateTriple(string pp, string prev, string cur, string term) {
        if (!Spell.Init()) return "NO SPELL";
        SpellResult sr = SpellCheck(cur, prev, pp, term);
        if (sr == null) return "-";
        if (sr.Fix == null) return sr.Options.Count > 0 ? "?" + sr.Options[0] : "-";
        return (sr.PrevFix ?? prev) + " " + sr.Fix;
    }
    // מילה אנגלית שנשארה אנגלית (prev) ואחריה מילה שהומרה לעברית (typed): מחזיר את שתיהן בעברית, או "-"
    public static string SimulatePrevEng(string prev, string typed, int minL) {
        if (!Spell.Init()) return "NO SPELL";
        minLetters = minL;
        var keys = new List<int>();
        foreach (char c in typed) keys.Add(CharToVk(c));
        int[] k = keys.ToArray();
        string ph = PrevEngHeb(prev);
        if (ph == null || Decide(KeysToEng(k), KeysToHeb(k), true, LetterCount(k)) != 1) return "-";
        return ph + " " + KeysToHeb(k);
    }
    // כןס ואז המילה הבאה. typedHeb = מה שעל המסך בפריסה העברית; nextTyped = המילה הבאה כפי שהופיעה על המסך
    // ("מים" בפריסה העברית, "nho" בפריסה האנגלית). מחזיר את שתי המילים בעברית, או "-"
    public static string SimulateNunNext(string typedHeb, string nextTyped, bool nextOnEnglishLayout) {
        if (!Spell.Init()) return "NO SPELL";
        var keys = new List<int>();
        foreach (char c in typedHeb) keys.Add(CharToVk(HebToEng(c)));
        int[] k = keys.ToArray();
        string eng = KeysToEng(k), heb = KeysToHeb(k);
        SpellResult sr;
        string r = DecidePlain(eng, heb, false, LetterCount(k), null, null, " ", out sr);
        string v = r == eng && sr == null ? NunPending(eng, heb) : null;
        if (v == null) return "-";
        keys.Clear();
        foreach (char c in nextTyped) keys.Add(CharToVk(nextOnEnglishLayout ? c : HebToEng(c)));
        k = keys.ToArray();
        string nextHeb = KeysToHeb(k);
        r = DecidePlain(KeysToEng(k), nextHeb, nextOnEnglishLayout, LetterCount(k), nextOnEnglishLayout ? eng : null, null, " ", out sr);
        string n = NunNextWord(nextOnEnglishLayout, nextHeb, r, sr);
        return n != null && NunNextHeb(v, n) ? v + " " + n : "-";
    }
    public static void SetAutoFixForTest(bool on) { autoFixOn = on; }
    public static bool RudeForTest(string w) { return Rude(w); }
    // מוסיף מילה תמימה לרשימה, כדי לבדוק את ההתנהגות בלי לכתוב קללה בבדיקות
    public static void AddRudeForTest(string w) { rudeExact.Add(Hash(w, 0)); }
    // כמה קללות יש ברשימות המילים הטעונות (צריך להיות 0)
    public static int CountRudeInListsForTest() {
        int n = 0;
        foreach (IEnumerable<string> list in new IEnumerable<string>[] { freq.Keys, pairIds.Keys, EnCommon, NunEnglish, loanWords })
            foreach (string w in list) if (Rude(w)) n++;
        return n;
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
[HebFixNS.App]::Run($PSScriptRoot, $MinLetters, $ReverseToo, [string[]]$ExcludedProcesses, '__VERSION__')
