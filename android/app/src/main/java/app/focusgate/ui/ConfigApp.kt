package app.focusgate.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FloatingActionButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Snackbar
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.focusgate.R
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.focusgate.Graph
import kotlinx.coroutines.launch

/** 新建规则时编辑页使用的占位标识 */
private const val NEW_RULE = "__new__"

private enum class Tab(@StringRes val label: Int, val icon: ImageVector) {
    RULES(R.string.tab_rules, Icons.Default.Lock),
    STATS(R.string.tab_stats, Icons.Default.DateRange),
    SETTINGS(R.string.tab_settings, Icons.Default.Settings),
}

/**
 * 配置界面的根:底部三个页签(规则 / 统计 / 设置),点开规则进入编辑页。
 * 页签和正在编辑的规则都保存在界面状态里,旋转屏幕不会丢。
 */
@Composable
fun ConfigApp() {
    val state by Graph.engine.state.collectAsStateWithLifecycle()
    // 打开界面时结算一次到期的待生效改动
    LaunchedEffect(Unit) { Graph.engine.start() }

    val current = state
    if (current == null) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        return
    }

    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    val notify: (String) -> Unit = { message ->
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            snackbar.showSnackbar(message)
        }
    }
    var tabIndex by rememberSaveable { mutableIntStateOf(0) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    val permissions by rememberPermissionStatus()
    val accessibility = rememberAccessibilityHealth(permissions)
    val now = rememberNow()
    val tab = Tab.entries[tabIndex]

    // 正在编辑的规则被删除或不存在时回到列表
    val editingId = editing
    val editingRule = if (editingId == null || editingId == NEW_RULE) null else current.rules.firstOrNull { it.id == editingId && !it.deleted }
    LaunchedEffect(editingId, editingRule) {
        if (editingId != null && editingId != NEW_RULE && editingRule == null) editing = null
    }

    Scaffold(
        containerColor = Color.Transparent,
        snackbarHost = { SnackbarHost(snackbar) { data -> Snackbar(data, shape = RoundedCornerShape(16.dp)) } },
        topBar = {
            if (editingId == null) {
                Row(
                    Modifier.fillMaxWidth().statusBarsPadding().padding(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    BrandMark(36.dp)
                    Text(stringResource(R.string.app_name), style = MaterialTheme.typography.titleLarge)
                }
            }
        },
        bottomBar = {
            if (editingId == null) {
                val line = MaterialTheme.colorScheme.outlineVariant
                NavigationBar(
                    modifier = Modifier.drawBehind { drawLine(line, Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx()) },
                    containerColor = MaterialTheme.colorScheme.surface,
                    tonalElevation = 0.dp,
                ) {
                    Tab.entries.forEachIndexed { i, t ->
                        NavigationBarItem(
                            selected = i == tabIndex,
                            onClick = { tabIndex = i },
                            icon = { Icon(t.icon, contentDescription = null) },
                            label = { Text(stringResource(t.label)) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = MaterialTheme.colorScheme.primary,
                                selectedTextColor = MaterialTheme.colorScheme.primary,
                                indicatorColor = MaterialTheme.colorScheme.primaryContainer,
                                unselectedIconColor = MaterialTheme.colorScheme.onSurfaceVariant,
                                unselectedTextColor = MaterialTheme.colorScheme.onSurfaceVariant,
                            ),
                        )
                    }
                }
            }
        },
        floatingActionButton = {
            if (editingId == null && tab == Tab.RULES) {
                ExtendedFloatingActionButton(
                    onClick = { editing = NEW_RULE },
                    icon = { Icon(Icons.Default.Add, contentDescription = null) },
                    text = { Text(stringResource(R.string.rules_add)) },
                    shape = CircleShape,
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                    elevation = FloatingActionButtonDefaults.elevation(4.dp, 2.dp, 4.dp, 4.dp),
                )
            }
        },
    ) { padding ->
        // 声明系统栏内边距已被消费:子页面里的顶栏和键盘内边距只补差值,不会重复留白
        val modifier = Modifier.padding(padding).consumeWindowInsets(padding)
        when {
            editingId != null -> {
                // 用规则标识作 key,切换规则时草稿重新初始化
                key(editingId) {
                    Box(modifier) {
                        RuleEditorScreen(
                            initial = editingRule,
                            state = current,
                            onClose = { editing = null },
                            notify = notify,
                        )
                    }
                }
            }
            tab == Tab.RULES -> RulesScreen(
                state = current,
                now = now,
                accessibility = accessibility,
                onNew = { editing = NEW_RULE },
                onEdit = { editing = it.id },
                notify = notify,
                modifier = modifier,
            )
            tab == Tab.STATS -> StatsScreen(current, now, modifier)
            else -> SettingsScreen(current, permissions, accessibility, notify, modifier)
        }
    }
}
