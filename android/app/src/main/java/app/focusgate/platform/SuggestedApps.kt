package app.focusgate.platform

/**
 * 选应用时排在最前面的“常用”应用包名,按推荐顺序排列。B 站、知乎排在最前面,
 * 与 Chrome 端添加网站时的预设保持一致;同一个应用的国际版、概念版等变体写在一起。
 */
val SUGGESTED_PACKAGES: List<String> = listOf(
    // 哔哩哔哩:正式版、国际版、概念版
    "tv.danmaku.bili",
    "com.bilibili.app.in",
    "com.bilibili.app.blue",
    // 知乎
    "com.zhihu.android",
    // 抖音、快手、小红书、微博、豆瓣
    "com.ss.android.ugc.aweme",
    "com.smile.gifmaker",
    "com.xingin.xhs",
    "com.sina.weibo",
    "com.douban.frodo",
    // 国际常用
    "com.google.android.youtube",
    "com.twitter.android",
    "com.reddit.frontpage",
    "com.instagram.android",
    "com.facebook.katana",
    "com.zhiliaoapp.musically",
    "com.netflix.mediaclient",
)

/**
 * 把已安装的应用分成两组:常用的(按 SUGGESTED_PACKAGES 的顺序)和其余的(保持原来的顺序)。
 *
 * apps: 已安装且可被守门的全部应用
 * 返回值: first 是常用应用,second 是其余应用
 */
fun splitSuggested(apps: List<AppInfo>): Pair<List<AppInfo>, List<AppInfo>> {
    val byPackage = apps.associateBy { it.packageName }
    val suggested = SUGGESTED_PACKAGES.mapNotNull { byPackage[it] }
    val suggestedSet = suggested.mapTo(HashSet()) { it.packageName }
    return suggested to apps.filter { it.packageName !in suggestedSet }
}
