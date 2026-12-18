/**
 * MacBreeze website script: language switch (简 / 繁 / EN), latest release lookup, copy button.
 * Simplified Chinese lives in the HTML itself and is captured on load, so the page reads
 * fine without JavaScript. Other languages are below, keyed by data-i18n / data-i18n-html.
 */
const SITE_CONFIG = {
  githubOwner: 'xmllein',
  githubRepo: 'MacBreeze',
  fallbackVersion: 'v0.1.0',
};

const I18N = {
  en: {
    'meta.title': 'MacBreeze — A light, local-first cleaner and menu bar monitor for macOS',
    'nav.skip': 'Skip to content',
    'nav.features': 'Features',
    'nav.safety': 'Safety & Privacy',
    'nav.architecture': 'Architecture',
    'nav.faq': 'FAQ',
    'nav.download': 'Download',
    'hero.pill': 'Native Swift · macOS 13+ · Free & open source',
    'hero.title1': 'Keep your Mac',
    'hero.title2': 'light and safe',
    'hero.lead': 'Clear caches and leftovers, find large files and duplicate photos, and keep an eye on CPU and memory. Every cleanup lists what it found before anything is removed, and most things go to the Trash. No account, offline by default.',
    'hero.download': 'Download for macOS',
    'hero.github': 'View source on GitHub',
    'hero.copy': 'Copy',
    'hero.copied': 'Copied',
    'metrics.memory': 'menu bar memory',
    'metrics.telemetry': 'telemetry and accounts',
    'metrics.tools': 'cleanup and system tools',
    'metrics.license': 'open-source license',
    'features.title': 'One app for storage and system care',
    'features.subtitle': 'Each feature is its own module: scan first, confirm, then act.',
    'f.scan.t': 'Smart Scan',
    'f.scan.d': 'Open JSON rules for system caches, logs, installers, iOS backups, and caches of Xcode, VS Code, WeChat, browsers, and more.',
    'f.uninstall.t': 'Uninstaller',
    'f.uninstall.d': 'Moves an app with its preferences, caches, containers, and launch agents to the Trash, and offers to clean up after apps you trash yourself.',
    'f.large.t': 'Large Files',
    'f.large.d': 'Finds files over 50 MB, grouped by type, so you can pick what you no longer need.',
    'f.dup.t': 'Duplicate Files',
    'f.dup.d': 'Size, head-and-tail sample, then full SHA-256: only files with identical contents are grouped.',
    'f.photo.t': 'Similar Photos',
    'f.photo.d': 'On-device perceptual hashing groups bursts and near-duplicates and suggests the sharpest shot.',
    'f.space.t': 'Space Analyzer',
    'f.space.d': 'Drill down your folders and see where the space went.',
    'f.startup.t': 'Startup Items',
    'f.startup.d': 'See launch agents and daemons, and turn off or remove the user-level ones you do not need.',
    'f.privacy.t': 'Privacy Guard',
    'f.privacy.d': 'Alerts you when the camera, microphone, or screen recording is in use, and points out the apps likely using it.',
    'f.speed.t': 'Speed Test',
    'f.speed.d': 'Latency, jitter, download, and upload, with a history.',
    'f.menubar.t': 'Menu Bar Monitor',
    'f.menubar.d': 'CPU, memory pressure, network, disk, temperature and fans, and top processes at a glance.',
    'safety.title': 'Delete with confidence',
    'safety.subtitle': 'The most important thing a cleaner does is not delete the wrong thing.',
    'safety.preview.t': 'Review, then confirm',
    'safety.preview.d': 'Results are listed item by item; only recommended items are preselected.',
    'safety.trash.t': 'Trash first',
    'safety.trash.d': 'Uninstall leftovers, large files, duplicates, and similar photos go to the Trash, so you can get them back.',
    'safety.guard.t': 'Path safety guard',
    'safety.guard.d': 'System folders, your home folder itself, and top-level folders like Desktop, Documents, and Downloads are always refused.',
    'safety.exact.t': 'Only what a rule matched',
    'safety.exact.d': 'Rules limited to some file types delete those files one by one, and excluded subfolders are left alone.',
    'privacy.title': 'Offline by default',
    'privacy.subtitle': 'Your file lists stay on your Mac.',
    'privacy.noaccount.t': 'No account, telemetry, or analytics',
    'privacy.noaccount.d': 'No usage data is collected.',
    'privacy.network.t': 'One network request: the speed test you start',
    'privacy.network.d': 'It connects to Cloudflare and Apple test endpoints and sends nothing personal.',
    'privacy.local.t': 'Settings and rules stay local',
    'privacy.local.d': 'View and change them anytime under Settings & Permissions.',
    'privacy.link': 'Read the full privacy policy →',
    'arch.title': 'Three processes, light footprint',
    'arch.subtitle': 'Inspired by lemon-cleaner, Stats, and Pearcleaner: only the menu bar part stays running, the main window quits when closed, and root work goes to an on-demand helper.',
    'arch.detail': 'Each feature is its own Swift module (<code>*Kit</code>) that depends only on the shared <code>CoreKit</code> and has its own tests. Folder scans use POSIX <code>fts_open</code>; system metrics come straight from Mach, BSD, and IOKit.',
    'arch.link': 'Read the architecture notes →',
    'arch.agent': 'Menu bar monitor · ~12–25 MB resident',
    'arch.arrow1': '↓ opens on demand',
    'arch.main': 'Main window · quits when closed',
    'arch.arrow2': '↓ XPC (on demand)',
    'arch.helper': 'Root helper · allow-listed paths · quits after 30 s idle',
    'faq.title': 'FAQ',
    'faq.q1': 'Do I need to turn on Full Disk Access?',
    'faq.a1': 'It is recommended. Without it, macOS blocks some cache and container folders and the scan skips them; everything else still works.',
    'faq.q2': 'Can I get back what Smart Scan removed?',
    'faq.a2': 'Smart Scan removes caches and logs directly, without the Trash; apps rebuild them when needed. Cautious items (the Trash, installers in Downloads, iOS backups) are not preselected, so check them before you select them.',
    'faq.q3': 'Why does System Diagnostics Logs say "not ready"?',
    'faq.a3': 'System folders need the privileged helper, which is off by default. Click Install helper in Settings & Permissions and allow it in System Settings → General → Login Items. Without it those items are skipped; all other cleanup works.',
    'faq.q4': 'Can I add my own cleanup rules?',
    'faq.a4': 'Yes. Put a rule JSON file in <code>~/Library/Application Support/MacBreeze/rules/</code> and it applies on your Mac. Contributions to the repository are welcome too; see CONTRIBUTING.md for the format.',
    'faq.q5': 'Does it run on Intel Macs?',
    'faq.a5': 'Yes. The universal download runs on Apple Silicon and Intel Macs with macOS 13 or later.',
    'download.title': 'Download MacBreeze for free',
    'download.subtitle': 'Universal for Apple Silicon and Intel. Free and open source.',
    'download.button': 'Download the latest version',
    'download.changelog': 'Changelog',
    'download.req': 'Requires macOS 13 Ventura or later',
    'footer.privacy': 'Privacy',
    'footer.issues': 'Report an issue',
    'footer.security': 'Security',
  },
  'zh-TW': {
    'meta.title': 'MacBreeze — 輕量、本機優先的 macOS 清理與選單列監控',
    'nav.skip': '跳到內文',
    'nav.features': '功能',
    'nav.safety': '安全與隱私',
    'nav.architecture': '架構',
    'nav.faq': '常見問題',
    'nav.download': '下載',
    'hero.pill': '原生 Swift · macOS 13+ · 免費開源',
    'hero.title1': '讓你的 Mac',
    'hero.title2': '清爽又安心',
    'hero.lead': '掃描快取與殘留、找出大型檔案與重複照片、即時看住 CPU 與記憶體。每次刪除前都先列出明細，大部分內容移到垃圾桶，可以救回。不需要帳號，預設不連網。',
    'hero.download': '下載 macOS 版',
    'hero.github': '在 GitHub 查看原始碼',
    'hero.copy': '複製',
    'hero.copied': '已複製',
    'metrics.memory': '選單列常駐記憶體',
    'metrics.telemetry': '遙測與帳號',
    'metrics.tools': '項清理與系統工具',
    'metrics.license': '開源授權',
    'features.title': '一個 App，顧好儲存空間與系統',
    'features.subtitle': '每項功能都是獨立模組：先掃描、再確認，然後才動手。',
    'f.scan.t': '智慧掃描',
    'f.scan.d': '依公開的 JSON 規則掃描系統快取、日誌、安裝檔、iOS 備份，以及 Xcode、VS Code、微信、瀏覽器等 App 快取。',
    'f.uninstall.t': 'App 移除',
    'f.uninstall.d': '連同偏好設定、快取、容器與啟動代理一起移到垃圾桶；拖進垃圾桶的 App 也會提示清理殘留。',
    'f.large.t': '大型檔案',
    'f.large.d': '找出 50 MB 以上的檔案並依類型分類，挑出不再需要的。',
    'f.dup.t': '重複檔案',
    'f.dup.d': '大小、首尾抽樣、完整 SHA-256 三步驗證，只把內容完全相同的檔案歸為一組。',
    'f.photo.t': '相似照片',
    'f.photo.d': '離線感知雜湊將連拍與近似照片分組，並依清晰度建議保留哪一張。',
    'f.space.t': '磁碟空間分析',
    'f.space.d': '逐層展開檔案夾，看清空間都用到哪裡。',
    'f.startup.t': '開機啟動項目',
    'f.startup.d': '檢視啟動代理與守護程式，停用或移除不需要的使用者層級項目。',
    'f.privacy.t': '隱私裝置守護',
    'f.privacy.d': '相機、麥克風或螢幕錄影被使用時立即提醒，並提示可能正在使用的 App。',
    'f.speed.t': '網路測速',
    'f.speed.d': '延遲、抖動、下載與上傳速度，並保留歷史紀錄。',
    'f.menubar.t': '選單列監控',
    'f.menubar.d': 'CPU、記憶體壓力、網速、磁碟、溫度與風扇、高佔用程序，一眼看全。',
    'safety.title': '刪得放心',
    'safety.subtitle': '清理工具最重要的是不刪錯東西。',
    'safety.preview.t': '先看明細，再確認',
    'safety.preview.d': '掃描結果逐項列出，只有「建議清理」預設勾選。',
    'safety.trash.t': '優先移到垃圾桶',
    'safety.trash.d': '移除殘留、大型檔案、重複檔案、相似照片都移到垃圾桶，可以救回。',
    'safety.guard.t': '路徑安全檢查',
    'safety.guard.d': '系統檔案夾、個人目錄本身，以及桌面、文件、下載項目等最上層檔案夾一律拒絕刪除。',
    'safety.exact.t': '只刪規則比對到的內容',
    'safety.exact.d': '依副檔名清理時逐一刪除符合的檔案，排除的子檔案夾原樣保留。',
    'privacy.title': '預設不連網',
    'privacy.subtitle': '你的檔案清單只留在你的 Mac 上。',
    'privacy.noaccount.t': '沒有帳號、遙測與統計',
    'privacy.noaccount.d': '不蒐集任何使用資料。',
    'privacy.network.t': '唯一的網路請求：你點選的測速',
    'privacy.network.d': '測速時連到 Cloudflare 與 Apple 的測速位址，不上傳個人資料。',
    'privacy.local.t': '設定與規則存在本機',
    'privacy.local.d': '隨時可以在「偏好設定與權限」中檢視與修改。',
    'privacy.link': '閱讀完整隱私權政策 →',
    'arch.title': '三程序，輕量常駐',
    'arch.subtitle': '參考 lemon-cleaner、Stats 與 Pearcleaner 的設計：只有選單列元件常駐，主視窗關閉就結束，需要 root 的操作交給依需求啟動的特權輔助程式。',
    'arch.detail': '每項功能是獨立的 Swift 模組（<code>*Kit</code>），只相依共用的 <code>CoreKit</code>，各有單元測試。檔案夾掃描採用 POSIX <code>fts_open</code>，系統指標直接讀取 Mach、BSD 與 IOKit 介面。',
    'arch.link': '查看架構文件 →',
    'arch.agent': '選單列監控 · 常駐約 12–25 MB',
    'arch.arrow1': '↓ 依需求開啟',
    'arch.main': '主視窗 · 關閉即結束，不佔記憶體',
    'arch.arrow2': '↓ XPC（依需求）',
    'arch.helper': 'root 輔助程式 · 白名單路徑 · 閒置 30 秒結束',
    'faq.title': '常見問題',
    'faq.q1': '需要開啟「完整磁碟取用權限」嗎？',
    'faq.a1': '建議開啟。沒有它，macOS 會擋住部分快取與容器檔案夾，掃描會略過這些位置，其他功能照常可用。',
    'faq.q2': '智慧掃描清掉的東西還能救回嗎？',
    'faq.a2': '智慧掃描清理的是快取與日誌，直接刪除、不經過垃圾桶；App 需要時會重新產生。「謹慎清理」項目（垃圾桶、下載項目裡的安裝檔、iOS 備份）預設不勾選，請確認後再選。',
    'faq.q3': '為什麼系統診斷日誌顯示「尚未就緒」？',
    'faq.a3': '清理系統層級檔案夾需要特權輔助程式，預設不安裝。到「偏好設定與權限」點選「安裝助手」，並在「系統設定 → 一般 → 登入項目」允許即可；未安裝時這些項目會略過，其他清理不受影響。',
    'faq.q4': '可以自己新增清理規則嗎？',
    'faq.a4': '可以。把規則 JSON 放進 <code>~/Library/Application Support/MacBreeze/rules/</code> 就會在本機生效；也歡迎提交到儲存庫讓大家都能用，格式見 CONTRIBUTING.md。',
    'faq.q5': '支援 Intel Mac 嗎？',
    'faq.a5': '支援。下載 universal 版即可在 Apple Silicon 與 Intel Mac 上執行，需要 macOS 13 或更新版本。',
    'download.title': '免費下載 MacBreeze',
    'download.subtitle': 'Apple Silicon 與 Intel 通用，開源免費。',
    'download.button': '下載最新版本',
    'download.changelog': '更新紀錄',
    'download.req': '需要 macOS 13 Ventura 或更新版本',
    'footer.privacy': '隱私權政策',
    'footer.issues': '回報問題',
    'footer.security': '安全',
  },
};

const SUPPORTED = ['zh-CN', 'zh-TW', 'en'];
const STORAGE_KEY = 'macbreeze.lang';

function captureDefaults() {
  const base = { 'meta.title': document.title, 'hero.copied': '已复制' };
  document.querySelectorAll('[data-i18n]').forEach((el) => { base[el.dataset.i18n] = el.textContent; });
  document.querySelectorAll('[data-i18n-html]').forEach((el) => { base[el.dataset.i18nHtml] = el.innerHTML; });
  I18N['zh-CN'] = base;
}

function detectLanguage() {
  const fromQuery = new URLSearchParams(location.search).get('lang');
  if (SUPPORTED.includes(fromQuery)) return fromQuery;
  try {
    const saved = localStorage.getItem(STORAGE_KEY);
    if (SUPPORTED.includes(saved)) return saved;
  } catch (_) { /* storage may be unavailable */ }
  const nav = (navigator.language || '').toLowerCase();
  if (nav.startsWith('zh')) {
    return /(tw|hk|mo|hant)/.test(nav) ? 'zh-TW' : 'zh-CN';
  }
  return 'en';
}

function applyLanguage(lang) {
  const dict = I18N[lang] || I18N['zh-CN'];
  const fallback = I18N['zh-CN'];
  const t = (key) => (key in dict ? dict[key] : fallback[key]);

  document.documentElement.lang = lang;
  document.title = t('meta.title');
  document.querySelectorAll('[data-i18n]').forEach((el) => { el.textContent = t(el.dataset.i18n); });
  document.querySelectorAll('[data-i18n-html]').forEach((el) => { el.innerHTML = t(el.dataset.i18nHtml); });
  document.querySelectorAll('[data-lang]').forEach((btn) => {
    btn.setAttribute('aria-pressed', String(btn.dataset.lang === lang));
  });
  try { localStorage.setItem(STORAGE_KEY, lang); } catch (_) { /* ignore */ }
  window.__currentLang = lang;
}

function setupCopyButtons() {
  document.querySelectorAll('[data-copy]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const target = document.querySelector(btn.dataset.copy);
      if (!target) return;
      try {
        await navigator.clipboard.writeText(target.textContent.trim());
        const dict = I18N[window.__currentLang] || I18N['zh-CN'];
        const original = btn.textContent;
        btn.textContent = dict['hero.copied'] || I18N['zh-CN']['hero.copied'];
        setTimeout(() => { btn.textContent = original; }, 1500);
      } catch (_) { /* clipboard may be blocked; the command stays selectable */ }
    });
  });
}

/** Points the download buttons at the latest universal DMG and shows its version. */
async function loadLatestRelease() {
  const { githubOwner, githubRepo, fallbackVersion } = SITE_CONFIG;
  const badges = document.querySelectorAll('[data-version]');
  badges.forEach((el) => { el.textContent = fallbackVersion; });
  try {
    const res = await fetch(`https://api.github.com/repos/${githubOwner}/${githubRepo}/releases/latest`, {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!res.ok) return;
    const release = await res.json();
    if (release.tag_name) badges.forEach((el) => { el.textContent = release.tag_name; });
    const dmg = (release.assets || []).find((a) => /universal\.dmg$/.test(a.name))
      || (release.assets || []).find((a) => /\.dmg$/.test(a.name));
    if (dmg) {
      document.querySelectorAll('[data-download]').forEach((a) => { a.href = dmg.browser_download_url; });
    }
  } catch (_) { /* offline or rate-limited: keep the Releases page link */ }
}

document.addEventListener('DOMContentLoaded', () => {
  captureDefaults();
  applyLanguage(detectLanguage());
  document.querySelectorAll('[data-lang]').forEach((btn) => {
    btn.addEventListener('click', () => applyLanguage(btn.dataset.lang));
  });
  setupCopyButtons();
  loadLatestRelease();
});
