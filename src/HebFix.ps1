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
        if (ignore.Contains(eng)) return 0;
        if (engLayout) {
            if (letters < minLetters || TechWord(eng, heb)) return 0;      // ssh, sudo, api נשארים
            if (!EnValid(eng) && Spell.HeOk(heb) && PlausibleHeb(heb)) return 1;
            // akh -> שלי: מילה עברית שכיחה מאוד, ובאנגלית זה לא מילה נפוצה (בודק האיות מקבל גם akh)
            if (eng.Length >= 3 && IsLetters(eng) && !EnCommon.Contains(eng) && Freq(FixFinals(heb)) >= VeryCommonHeb && Spell.HeOk(heb)) return 1;
        } else if (reverse) {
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
    const string EnCommonList = "the and for that you with this was are have not but from your all his they one can will just like about out what has when more were who had their there her which time get been would she new people how some also them now other its our than good only after first him into know see two make over think any then could back these want because well said way most much very where even should may here need really did right work year years being day too going before off why made still take got many never those life say world down great through last while best such love man home long look something use same used both every come part state three around between always better find help high little old since another does own things under during game thing give house place school again next each without against end found must show big feel sure team ever family keep might please put money free second someone away left number city days lot name night play until company doing few let real called different having set thought done however getting god government group looking public top women business care start system times week already anything case nothing person today change enough everything full live making point read told yet bad four hard mean once support tell including music power seen states stop water based believe call head men national small took white came far job side though try went yes actually american later less line order party run says service country open season shit thank children everyone general trying united using area black following law makes together war whole car face five kind maybe per president story working course games health hope important least means news within able book early friends information local post thanks video young ago others social talk court fact given guys half hand level mind often single become body coming control death food guy hours office pay problem south true almost fuck history known large lost research room several started taking university win wrong along anyone else girl john matter pretty remember air bit friend hit needs nice playing probably saying understand yeah york class close comes idea international looks past possible wanted cause due happy human members months move question series wait woman ask community data late leave north saw special watch either fucking future light low million morning police short stay taken age buy deal rather reason red report soon third turn whether among check development form further heart minutes myself services yourself act although asked child fire fun living major media phone players art behind building easy gonna market near non plan political quite six talking west works according available education final former front kids list ready sometimes son street bring college current example experience heard london meet program type baby chance father march process song study word across action clear gave gets himself month outside self students words board cost cut field held instead main moment mother road seems thinking town wants department energy fight fine force hear issue played points price rest results running shows space summer term wife america beautiful date goes killed land miss project sex shot site strong account especially eyes include june parents period position record similar total above club common died film happened knew lead likely military perfect personal security share won april center county couple dead english happen hold industry inside issues online player private problems return rights sense star test view weeks break british companies event higher hour member middle needed present result sorry takes training wish answer boy design finally girls gold gone guess interest july king learn policy society added alone average bank brought certain church east hands hot longer medical movie original park performance press received role sent themselves tried worked worth areas became bill books cool director exactly giving ground meeting provide questions relationship september sound source usually value evidence follow lives official production rate reading round save stand stuff tax whatever amount blue countries david drive eat fall fast federal feeling felt green league management match model picture size step trust central changes england forward groups hey key mom page paid range review science trade upon various attention brother cannot character chief cup football hate james led looked lower natural october property quality send style vote amazing august blood china complete dog economic hell involved itself language lord november oil related serious stage terms title add article attack born damn decided decision enjoy entire french january kill met perhaps poor release situation technology turned website written choice code considered continue council cover currently door election european events financial foreign hair increase legal lose michael pick race seem seven sign simple simply staff super union walk washington bed began built career changed crazy daily daughter december die difficult figure hospital knows loss modern ones paper parts popular published safe starting systems version voice whose writing army australia earth forget goal huge internet listen okay practice rules sea sir success towards waiting ways access base below created deep followed lol mark missing offer pass professional released risk schools sleep table ten truth ball box build card cases dark district europe george india mine minister note percent piece products recent seeing straight visit wall wanna wrote allowed boys culture etc fans february gives growth included married officer pain paul places respect response river rock shall speak specific standard tonight write album century charge cold create effect eight except eye funny limited moving network peace provided recently required sales spent store student tomorrow track via watching weight addition ahead allow anti association beat brown capital chinese committee conference difference double expect gas island moved normal plans population potential pressure radio russian station text treatment western ass beginning california campaign certainly completely content credit cross described despite female focus husband ice individual interesting join kept leading loved message miles nearly particular previous quickly region reported section sort speed travel consider contact drop fair feet jesus kid link positive sale throughout tour welcome absolutely additional beyond conditions earlier extra forces immediately jobs leaving minute nature numbers quick sell significant studies unless winning agree canada clean computer construction episode favorite income justice levels manager movement photo posted safety san scene sold sounds spend statement sun teams ability announced asking calling coach collection continued costs definitely designed expected friday gun happens heavy includes knowledge particularly search subject train wide wow author centre claim dad developed fear fit generally german global goals gotta hotel interested judge lady leader letter lines material named nobody opportunity plus pre product regular secretary sister stories unit workers annual anymore bar battle brain contract degree families features finished floor france growing hurt image insurance majority meant opening opinion physical pro reach rule seriously sports stupid successful active administration approach australian biggest cancer civil dance defense direction independent master none reasons russia ship stock trump weekend wonder worst africa awesome band beach cash clearly commercial compared effort ended fan fighting imagine impact lack latest learning multiple older operation organization passed pictures protect secret senior spring sunday telling wear activities address analysis anyway bought calls choose christmas color commission competition details direct dream easily finish grand increased indian literally luck marriage names necessary patients resources rich skin speaking supposed sweet thus touch yesterday caught closed congress damage directly disease doctor doubt drink driving established facebook feels fish gay germany glad greater grow largest machine notice overall planning professor programs records reports shown sit trip associated basic captain carry cars crime effective effects explain fully highly holding japan laws male mrs parties plant reality smith spot texas winter worse advice agreement award block broken caused challenge characters christian comment equipment eventually helped holy killing lived lots nation otherwise peter prices primary purpose rates responsible shop showing sick teacher theory uses william agency avoid camera catch cell coast comments drug economy environment executive foot hall mass meaning mission nine officers operations politics pop produced ran saturday status therefore trial truly weather activity app application claims coffee complex condition division evening flight freedom google heat highest interview library located location murder obama offered putting queen seconds showed sitting standing stars walking accept actual appear attempt broke channel distance eating exchange fat fell finding glass learned losing mobile northern opened placed powerful prior protection reached receive religious ride robert royal screen serve signed slow species speech traffic tree types wearing whom wonderful agreed airport animals appears begin benefits bottom cities demand engine everybody famous ideas investment keeping lie notes partner plays raised runs sad solution songs sources southern square stopped structure thomas traditional twice wind worry americans appeared becomes brand bus cent chicago count covered critical digital forced fourth fresh lake mental mentioned missed mostly mouth owner photos previously realize remain scale score separate smart starts surface throw tom totally twitter views wedding acting actions african arms benefit budget click estate failed faith fashion feature fund generation hearing hill jack larger louis metal mid";
    static readonly HashSet<string> EnCommon = new HashSet<string>(EnCommonList.Split(' '));

    // מילה רגילה (בלי Caps Lock): תיקון פריסה, ואם לא היה כזה, תיקון כתיב.
    // מחזיר את התיקון האוטומטי או null. sr = תוצאת בדיקת הכתיב (הצעות לחלון), או null
    static string DecidePlain(string eng, string heb, bool engLayout, int letters, string prev, string pp, string term, out SpellResult sr) {
        sr = null;
        int t = Decide(eng, heb, engLayout, letters);
        if (t != 0) return t == 1 ? heb : eng;
        if (engLayout || !spellOn || ignore.Contains(eng)) return null;
        sr = SpellCheck(heb, prev, pp, term);
        return sr == null ? null : sr.Fix;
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
    static Dictionary<string, int> freq = new Dictionary<string, int>();

    // סוג הטעות, מהסביר לפחות סביר
    enum Edit { Final, Sound, Adjacent, Sound2, Transpose, Extra, MissingVowel, Missing, ExtraOther }
    class Cand { public string Word; public Edit Kind; public double Score; }
    public class SpellResult {
        public string Fix;        // התיקון האוטומטי, או null
        public string PrevFix;    // תיקון של המילה הקודמת (עם/אם, לא/לו), או null
        public List<string> Options = new List<string>(); // ההצעות, מהסבירה ביותר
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
        if (freq.TryGetValue(w, out f)) return f;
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
        "קונפיג אפדייטים פאץ' טרמינל לינוקס אובונטו דוקר קוברנטיס וורדפרס";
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

    // לא מציעים קללות (רשימת השכיחות לקוחה מכתוביות)
    static readonly string[] RudeParts = { "זיין", "זדיין", "שרמוט", "זונה", "סקס", "מזדיי", "כוסית", "כוסאמ" };
    // מילים שלמות (עם אותיות שימוש): לא כחלק ממילה, כי מאזין ולהזין תקינות
    static readonly HashSet<string> RudeWords = new HashSet<string> { "זין", "זיון", "זיונים", "שמוק", "מניאק", "חרא", "תחת", "ציצים", "פלוץ" };
    static bool Rude(string w) {
        foreach (string r in RudeParts) if (w.Contains(r)) return true;
        for (int i = 0; i <= 2 && i < w.Length; i++) {
            if (i > 0 && "ובהלשכמ".IndexOf(w[i - 1]) < 0) break;
            if (RudeWords.Contains(w.Substring(i))) return true;
        }
        return false;
    }

    // כל המילים התקינות במרחק טעות אחת
    static List<Cand> Candidates(string w) {
        var seen = new HashSet<string> { w };
        var list = new List<Cand>();
        bool haveFreq = freq.Count > 0;
        Action<string, Edit> add = (n, kind) => {
            if (!IsLoan(n)) n = FixFinals(n); // לועזית נכתבת לפעמים בלי אות סופית (וואטסאפ)
            if (n.Length < 2 || !seen.Add(n) || ignore.Contains(n)) return;
            // טעויות שמייצרות הרבה מועמדים: רק מילים מרשימת השכיחות (מהיר, ופחות מילים נדירות)
            if (kind > Edit.Sound && haveFreq && Freq(n) == 0) return;
            if (!(Spell.HeOk(n) || CommonVariant(n) || IsLoan(n)) || Rude(n)) return; // מילון Windows: שמות וסלנג מרשימת השכיחות לא מוצעים
            list.Add(new Cand { Word = n, Kind = kind });
        };
        add(w, Edit.Final); // אות סופית באמצע מילה, או רגילה בסוף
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
        // אות מיותרת: כפולה, ו/י, או מקש סמוך לשכנה שלה = טעות הקלדה רגילה. אחרת (רזין, קרקוב) זה כנראה שם: רק הצעה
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

    // טעויות נפוצות שבודק האיות של Windows מקבל כמילה תקינה. רק מילים שאינן קיימות בעברית
    static readonly Dictionary<string, string> KnownTypos = new Dictionary<string, string> {
        { "שחכתי", "שכחתי" }, { "שחכת", "שכחת" }, { "שחכנו", "שכחנו" }, { "שחכתם", "שכחתם" }, { "שחכה", "שכחה" }, { "שחכו", "שכחו" },
        { "עיקוב", "עיכוב" }, { "העיקוב", "העיכוב" }, { "בעיקוב", "בעיכוב" }, { "לעיקוב", "לעיכוב" }, { "מהעיקוב", "מהעיכוב" }, { "עיקובים", "עיכובים" }
    };

    static SpellResult SpellCheck(string w, string prev, string pp, string term) {
        if (ignore.Contains(w)) return null;
        foreach (char c in w) if (!IsHebLetter(c)) return null;
        SpellResult ctx = ContextFix(prev, pp, w, term);
        if (ctx != null) return ctx;
        if (w.Length < 3) return null;
        for (int i = 2; i < w.Length; i++) if (w[i] == w[i - 1] && w[i] == w[i - 2]) return null; // חחח, ההה
        string known;
        if (KnownTypos.TryGetValue(w, out known)) {
            var k = new SpellResult(); k.Options.Add(known);
            if (autoFixOn) k.Fix = known;
            return k;
        }
        if (Spell.HeOk(w) || IsLoan(w)) return null;
        List<Cand> cands = Candidates(w);
        // מילה שבודק האיות דוחה אבל מופיעה ברשימת השכיחות (סלנג, שמות, וגם טעויות נפוצות כמו שחכתי):
        // מתקנים רק אם יש מילה קרובה שכיחה בהרבה (שכחתי)
        int fw = Freq(w);
        if (fw >= KnownFreq) cands.RemoveAll(c => Freq(c.Word) < (long)fw * MuchMoreCommon);
        if (cands.Count == 0) return null;
        foreach (Cand c in cands) c.Score = Score(c, prev);
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        var r = new SpellResult();
        for (int i = 0; i < cands.Count && i < MaxOptions; i++) r.Options.Add(cands[i].Word);
        Cand top = cands[0];
        // בטוחים מספיק: המילה שכיחה, או שיש רק אפשרות אחת והיא אות סופית או אות שנשמעת אותו דבר
        bool sure = (freq.Count > 0 && Freq(top.Word) >= AutoFreq) || (cands.Count == 1 && top.Kind <= Edit.Sound);
        // תיקון אוטומטי רק כשהמילה המובילה עדיפה בבירור על השנייה. אחרת רק הצעה בחלון
        if (cands.Count > 1 && top.Score - cands[1].Score < NeedMargin(top.Kind)) sure = false;
        // מילה שבאה אחרי תואר (משפחת, מר, הרב) היא כנראה שם: לא משנים אותה
        string pv0;
        if (top.Kind == Edit.ExtraOther || (prev != null && NameTitles.Contains(NoVav(prev, out pv0)))) sure = false;
        if (sure && autoFixOn) r.Fix = top.Word;
        return r;
    }

    // כמה המילה המובילה צריכה לעלות על השנייה בציון (בערך log של יחס הסבירות) כדי לתקן אוטומטית
    static double NeedMargin(Edit k) {
        switch (k) {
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
        { "ביחד|אם", "עם" }, { "יחד|אם", "עם" }, { "בשיתוף|אם", "עם" }, { "להתמודד|אם", "עם" }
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
        "שואל אותך", "לי מושג", "לו מושג", "לא ברור", "לא בטוח", "לא בטוחה", "תבדוק בבקשה"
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
    const double SuggestRatio = 8;     // הצעה בחלון אם האפשרות השנייה שכיחה לפחות פי כך אחרי המילה הקודמת
    static Dictionary<string, int> pairIds = new Dictionary<string, int>();
    static long[] pairTotals = new long[0];    // לכל מילה: כמה פעמים באה אחריה מילה עברית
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
        if (PairTotal(before) > 0) {
            sx *= Math.Max(PairCount(before, x), PairMissing);
            sy *= Math.Max(PairCount(before, y), PairMissing);
        }
        return sy >= DecideRatio * sx;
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
        Array.Sort(k, q);
        // קודם המערכים ואז המילון: עד שהמילון מוחלף, החיפוש לא מוצא כלום (בטוח מכל תהליכון)
        pairTotals = totals.ToArray(); pairKeys = k; pairQ = q; pairIds = ids;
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
    class Last { public string orig, conv, key, term, word; public bool origHeb, convHeb, auto, caps, spell; public int[] keys; }
    static string prevWord; // המילה העברית הקודמת, אם אחריה רווח (רק להקשר: עם/אם, לא/לו ודירוג הצעות, בזיכרון בלבד)
    static string prevPrev; // המילה שלפניה, אם גם היא עברית ואחריה רווח. תקפה רק כש-prevWord לא null
    static string prevEng;  // המילה האנגלית הקודמת (כפי שהוקלדה) שנשארה באנגלית, אם אחריה רווח והיא תחילת רצף אנגלי: to לפני tbh (אני). בזיכרון בלבד
    static int engRun;      // כמה מילים אנגליות שנשארו אנגליות רצופות לפני המילה הנוכחית (prevEng רק כשזו הראשונה)
    static void ForgetPrev() { prevWord = null; prevEng = null; engRun = 0; }
    // האם המילה האנגלית שנשארה (to) היא בעצם עברית נפוצה ותקינה (אם)? מחזיר את הצורה העברית, או null. בודק איות, לכן מחוץ ל-hook
    static string PrevEngHeb(string eng) {
        if (eng == null || eng.Length < 2 || !IsLetters(eng) || ignore.Contains(eng)) return null;
        var sb = new StringBuilder();
        foreach (char c in eng) sb.Append(EngToHeb(c));
        string heb = sb.ToString();
        if (TechWord(eng, heb) || Freq(FixFinals(heb)) < KnownFreq || !Spell.HeOk(heb) || !PlausibleHeb(heb)) return null;
        return heb;
    }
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

        var l = new Last(); l.origHeb = isHeb;
        Func<string> decide;   // מחזיר את המילה המתוקנת, או null
        string manual;         // ההמרה ל-Ctrl+Shift+Space אם לא תוקן אוטומטית
        SpellResult sr = null; // תיקון כתיב או הצעות (המילה נשארת בעברית)
        string prevEngHeb = null; // הצורה העברית של המילה האנגלית הקודמת, אם גם היא צריכה להתהפך
        if (kind == 0) {
            l.orig = isEng ? eng + tE : heb + tH;
            l.key = eng;
            manual = isEng ? heb : eng;
            decide = () => {
                string r = DecidePlain(eng, heb, isEng, letters, prev, pp, tH, out sr);
                // tbh הומרה ל"אני" והמילה שלפניה (to) נשארה באנגלית: בודקים אם to היא בעצם "אם"
                if (isEng && r != null && r == heb && sr == null && pEng != null) prevEngHeb = PrevEngHeb(pEng);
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
        if (!blocked) {
            var task = Task.Run(decide); // בדיקת איות מחוץ ל-hook
            if (task.Wait(400)) { fix = task.Result; res = sr; } // אם הבדיקה לא הסתיימה בזמן, אין תיקון
        }
        l.auto = fix != null;
        bool spelled = res != null;
        l.spell = spelled && l.auto;
        if (spelled) { l.key = heb; l.keys = keys; l.term = tH; l.word = heb; }
        string conv = fix ?? manual;
        l.convHeb = l.spell || conv == heb;
        l.conv = conv + (l.convHeb ? tH : tE);
        int back = keys.Length;
        if (spelled && res.PrevFix != null) {
            // עם/אם או לא/לו במילה הקודמת: מחליפים את שתי המילים
            l.orig = prev + " " + l.orig;
            l.conv = res.PrevFix + " " + l.conv;
            l.key = prev + " " + heb;
            back += prev.Length + 1;
        }
        bool prevEngFixed = false;
        if (prevEngHeb != null && kind == 0 && isEng && l.auto && l.convHeb && !l.origHeb && !spelled) {
            // to tbh -> אם אני: המילה הקודמת נשארה באנגלית כי היא מילה באנגלית, אבל ההמשך הוא עברית. מחליפים את שתיהן
            prevEngFixed = true;
            l.orig = pEng + " " + l.orig;
            l.conv = prevEngHeb + " " + l.conv;
            back += pEng.Length + 1;
        }
        if (tE != null) last = l;

        // מה שעל המסך עכשיו, לצורך ההקשר של המילה הבאה
        bool hebNow = l.auto ? l.convHeb : isHeb;
        if (kind == 0 && tE == " " && hebNow && !blocked) {
            prevWord = l.auto ? conv : heb;
            prevPrev = spelled && res.PrevFix != null ? res.PrevFix : (prevEngFixed ? prevEngHeb : prev);
        }
        // מילה אנגלית שנשארה אנגלית ואחריה רווח: אולי המילה הבאה תתברר כעברית, ואז גם היא הייתה עברית. רק מילה ראשונה ברצף אנגלי
        if (kind == 0 && isEng && !l.auto && !blocked && tE == " ") { prevEng = pRun == 0 ? eng : null; engRun = pRun + 1; }

        // חלון ההצעות: במצב אוטומטי רק כשיש עוד אפשרויות (ואז גם המילה המקורית), אחרת כל ההצעות
        List<string> opts = null;
        if (spelled && res.PrevFix == null && tE != null) {
            opts = new List<string>();
            foreach (string o in res.Options) if (o != fix) opts.Add(o);
            if (l.auto && opts.Count == 0) opts = null;
        }
        if (opts != null) ShowBar(l, opts, fg);

        if (!l.auto) return false;

        SwitchLayout(l.convHeb);
        Replace(back, l.conv, tE == null ? vk : 0, l.caps);
        if (opts == null) {
            string msg = (spelled ? "תיקון כתיב: " : "תוקן ל: ") + (res != null && res.PrevFix != null ? res.PrevFix + " " + fix : (prevEngFixed ? prevEngHeb + " " + fix : fix));
            if (l.convHeb != l.origHeb) msg += "\n" + (l.convHeb ? "המקלדת הוחלפה לעברית" : "המקלדת הוחלפה לאנגלית");
            if (l.caps) msg += "\n" + "Caps Lock כובה";
            Notify(msg);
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
        const string Hint = "Ctrl+Shift+Space לביטול";
        readonly string[] lines;
        readonly Font main, small;
        readonly int textW, lineH, smallH, icon;
        public readonly Size Size;
        public ToastArt(string msg) {
            lines = msg.Split('\n');
            main = BarForm.BarFont(11.5f); small = BarForm.BarFont(9f);
            using (var bmp = new Bitmap(1, 1)) using (var g = Graphics.FromImage(bmp)) {
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                foreach (string l in lines) textW = Math.Max(textW, (int)Math.Ceiling(g.MeasureString(l, main).Width));
                textW = Math.Max(textW, (int)Math.Ceiling(g.MeasureString(Hint, small).Width));
                lineH = (int)Math.Ceiling(main.GetHeight(g)); smallH = (int)Math.Ceiling(small.GetHeight(g));
            }
            icon = S(26);
            Size = new Size(S(16) + icon + S(12) + textW + S(18), Math.Max(icon + S(20), lines.Length * lineH + smallH + S(20)));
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
                    float y = (Size.Height - (lines.Length * lineH + smallH)) / 2f;
                    foreach (string l in lines) {
                        g.DrawString(l, main, Brushes.White, new RectangleF(right - textW, y, textW, lineH), sf); y += lineH;
                    }
                    using (var dim = new SolidBrush(Color.FromArgb(205, 225, 245)))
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

        public void Pop(string msg, Point caret, bool hasCaret, Rectangle area) {
            art = new ToastArt(msg);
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
    public static void SaveToastPreview(string msg, double check, string path, string fontFile) {
        fontPath = fontFile;
        using (var b = new ToastArt(msg).Draw(check)) b.Save(path, System.Drawing.Imaging.ImageFormat.Png);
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
    static void ShowBar(Last l, List<string> opts, IntPtr fg) {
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
                bar.ShowOptions(all, auto, full, work);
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
        IntPtr fg = GetForegroundWindow();
        if (fg != wordWnd) return;
        foreach (int k in buf) if (k < 0 || (k & (SH | CP)) != 0) return;
        int[] typed = buf.ToArray();
        string tail = LangOf(fg) == 0x0D ? KeysToHeb(typed) : KeysToEng(typed);
        string screen = l.auto ? l.conv : l.orig;
        string w = barOptions[idx];
        Replace(screen.Length + typed.Length, w + l.term + tail, 0);
        bool original = w == l.word;
        if (original) AddIgnore(l.word); // המשתמש בחר במילה שהקליד: לא לתקן אותה שוב
        l.conv = w + l.term; l.convHeb = true; l.auto = !original; l.spell = l.auto;
        if (l.auto) l.orig = l.word + l.term;
        if (typed.Length == 0) { last = original ? null : l; prevWord = l.term == " " ? w : null; }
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
        public void ShowOptions(List<string> opts, bool auto, Rectangle full, Rectangle work) {
            panel.SuspendLayout();
            foreach (Control c in panel.Controls) c.Dispose();
            panel.Controls.Clear();
            for (int i = 0; i < opts.Count; i++) {
                int idx = i;
                bool original = auto && i == opts.Count - 1;
                Add((i + 1) + "  " + (original ? "\u201D" + opts[i] + "\u201C" : opts[i]), original ? Color.Silver : Color.White, 12f,
                    delegate { Pick(idx); });
            }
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
    static void SetAutoFix(bool on) {
        autoFixOn = on;
        if (autoFixItem != null) autoFixItem.Checked = on;
        SaveSettings();
    }
    static void SaveSettings() {
        if (settingsPath == null) return;
        try { File.WriteAllText(settingsPath, "notify=" + (notifyOn ? "1" : "0") + Environment.NewLine + "spell=" + (spellOn ? "1" : "0") + Environment.NewLine
            + "autofix=" + (autoFixOn ? "1" : "0") + Environment.NewLine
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
        tray.Text = p ? "HebFix - מושהה" : "HebFix - פעיל";
        pauseItem.Text = p ? "הפעל" : "השהה";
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
    // קורא את התשובה של GitHub (releases/latest). null = אין גרסה חדשה יותר. Url ריק = אין קובץ עם טביעת אצבע
    public static UpdateInfo ParseRelease(string json, string current) {
        Version cur, rel;
        var t = Regex.Match(json, "\"tag_name\"\\s*:\\s*\"(v?[0-9.]+)\"");
        if (!t.Success || !TryVer(current, out cur) || !TryVer(t.Groups[1].Value, out rel) || rel <= cur) return null;
        var u = new UpdateInfo(); u.Version = t.Groups[1].Value.TrimStart('v');
        var a = Regex.Match(json, "\"digest\"\\s*:\\s*\"sha256:([0-9a-f]{64})\"[^{}]*?\"browser_download_url\"\\s*:\\s*\"(https://github\\.com/"
            + Regex.Escape(Repo) + "/releases/download/[^\"]+\\.zip)\"");
        if (a.Success) { u.Sha256 = a.Groups[1].Value; u.Url = a.Groups[2].Value; }
        return u;
    }
    static string shownVersion;
    // ---------- רשימת המילים שלא יתוקנו (ignore-words.txt) ----------
    static Form ignoreForm;
    static void RemoveFromIgnoreFile(List<string> removed) {
        // כותבים מחדש מהקובץ עצמו, לא מהזיכרון: מילים שנוספו רק לסשן הנוכחי (Backspace אחרי תיקון) לא נשמרות לקובץ
        if (ignorePath == null || !File.Exists(ignorePath)) return;
        try {
            var keep = new List<string>();
            foreach (var line in File.ReadAllLines(ignorePath)) { var w = line.Trim(); if (w.Length > 0 && !removed.Contains(w)) keep.Add(w); }
            File.WriteAllLines(ignorePath, keep.ToArray());
        } catch { }
    }
    static void ShowIgnoreList() {
        if (ignoreForm != null && !ignoreForm.IsDisposed) { ignoreForm.Activate(); return; }
        var f = new Form();
        ignoreForm = f;
        f.Text = "מילים שלא יתוקנו";
        f.RightToLeft = RightToLeft.Yes; f.RightToLeftLayout = true;
        f.Font = SystemFonts.MessageBoxFont;
        f.FormBorderStyle = FormBorderStyle.FixedDialog; f.MaximizeBox = false; f.MinimizeBox = false; f.ShowInTaskbar = false;
        f.StartPosition = FormStartPosition.CenterScreen; f.TopMost = true;
        f.ClientSize = new Size(340, 380);

        var info = new Label();
        info.Text = "מילים ש-HebFix לא יתקן (נוספו כשביטלת תיקון). בחר מילים ולחץ \"הסר\" כדי שיתוקנו שוב.";
        info.Dock = DockStyle.Top; info.Height = 44; info.Padding = new Padding(8, 8, 8, 0);
        var empty = new Label();
        empty.Text = "אין מילים ברשימה"; empty.Dock = DockStyle.Top; empty.Height = 28; empty.Padding = new Padding(8, 6, 8, 0);
        var list = new ListBox();
        list.SelectionMode = SelectionMode.MultiExtended; list.Dock = DockStyle.Fill; list.IntegralHeight = false;
        var buttons = new FlowLayoutPanel();
        buttons.Dock = DockStyle.Bottom; buttons.Height = 44; buttons.Padding = new Padding(6);
        var remove = new Button(); remove.Text = "הסר"; remove.AutoSize = true; remove.Enabled = false;
        var close = new Button(); close.Text = "סגור"; close.AutoSize = true;
        buttons.Controls.Add(remove); buttons.Controls.Add(close);

        var words = new List<string>(ignore);
        words.Sort(StringComparer.OrdinalIgnoreCase);
        foreach (string w in words) list.Items.Add(w);
        Action refresh = delegate { empty.Visible = list.Items.Count == 0; remove.Enabled = list.SelectedItems.Count > 0; };
        list.SelectedIndexChanged += delegate { refresh(); };
        remove.Click += delegate {
            var sel = new List<string>();
            foreach (object o in list.SelectedItems) sel.Add((string)o);
            if (sel.Count == 0) return;
            foreach (string w in sel) { ignore.Remove(w); list.Items.Remove(w); }
            RemoveFromIgnoreFile(sel);
            refresh();
        };
        close.Click += delegate { f.Close(); };
        f.CancelButton = close;
        // סדר ההוספה: Fill ראשון, כדי שה-Docking של האחרים יקבל קדימות
        f.Controls.Add(list); f.Controls.Add(empty); f.Controls.Add(info); f.Controls.Add(buttons);
        refresh();
        try { f.ShowDialog(); } finally { f.Dispose(); ignoreForm = null; }
    }

    static void ShowAbout() {
        string page = "https://github.com/" + Repo;
        if (MessageBox.Show("HebFix גרסה " + shownVersion + "\n\nתיקון עברית שהוקלדה באנגלית (ולהפך) ותיקון כתיב. הכל רץ על המחשב שלך.\n\n"
            + "אתר הכלי: https://ah-smart-tools.github.io/HebFix/\nקוד המקור: " + page + "\nדיווח על בעיה או הצעה: " + page + "/issues\n\nקוד פתוח ברישיון MIT, מאת AH-smart-tools.\n\nלפתוח את דף דיווח הבעיות?",
            "אודות HebFix", MessageBoxButtons.YesNo, MessageBoxIcon.Information, MessageBoxDefaultButton.Button2,
            MessageBoxOptions.RtlReading | MessageBoxOptions.RightAlign) == DialogResult.Yes)
            try { Process.Start(page + "/issues"); } catch { }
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
            LoadFreq(Path.Combine(dir, "he-freq.txt"));
            fontPath = Path.Combine(dir, "Rubik-Medium.ttf");
            string pairsPath = Path.Combine(dir, "he-pairs.txt.gz");
            Task.Run(() => { try { LoadPairs(pairsPath); } catch { } }); // ברקע, כדי לא לעכב את ההפעלה. עד שנטען: בלי צמדים
            settingsPath = Path.Combine(dir, "settings.txt");
            if (File.Exists(settingsPath)) foreach (var line in File.ReadAllLines(settingsPath)) {
                // כבויים רק אם המשתמש כיבה
                if (line.Trim() == "notify=0") notifyOn = false;
                if (line.Trim() == "spell=0") spellOn = false;
                if (line.Trim() == "autofix=0") autoFixOn = false;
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

            var menu = new ContextMenuStrip();
            pauseItem = new ToolStripMenuItem("השהה", null, delegate { SetPaused(!paused); });
            menu.Items.Add(pauseItem);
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
            menu.Items.Add(new ToolStripMenuItem("מילים שלא יתוקנו...", null, delegate { ShowIgnoreList(); }));
            updatesItem = new ToolStripMenuItem("בדיקת עדכונים פעם בשבוע", null, delegate { SetUpdates(updatesOn != 1); });
            updatesItem.Checked = updatesOn == 1;
            if (appVersion != null) menu.Items.Add(updatesItem);
            if (appVersion != null) menu.Items.Add(new ToolStripMenuItem("בדוק עדכונים עכשיו", null, delegate { CheckForUpdate(true); }));
            installItem = new ToolStripMenuItem("התקן עדכון", null, delegate { InstallUpdate(); });
            installItem.Font = new Font(installItem.Font, FontStyle.Bold);
            installItem.Visible = false;
            menu.Items.Insert(0, installItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("אודות", null, delegate { ShowAbout(); }));
            menu.Items.Add(new ToolStripMenuItem("יציאה", null, delegate { Application.ExitThread(); }));
            tray = new NotifyIcon(); tray.ContextMenuStrip = menu; tray.Visible = true;
            tray.DoubleClick += delegate { SetPaused(!paused); };
            tray.BalloonTipClicked += delegate { if (updBalloon) InstallUpdate(); };
            tray.BalloonTipClosed += delegate { updBalloon = false; };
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
    public static void SetAutoFixForTest(bool on) { autoFixOn = on; }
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
