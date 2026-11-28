package app.focusgate.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.core.Settings
import app.focusgate.data.AppState
import app.focusgate.engine.ImportResult
import app.focusgate.engine.SaveSettingsResult
import app.focusgate.platform.PermissionStatus
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate

private val COOLDOWN_POOL = listOf(0, 5, 10, 15, 30, 60, 120)

/**
 * 设置页:冷静期、通知开关、数据导入导出、权限与保活指引。
 *
 * state: 当前全部状态
 * now: 当前时间(用于冷静期缩短的倒计时)
 * permissions: 权限状态
 * notify: 弹出提示
 */
@Composable
fun SettingsScreen(state: AppState, now: Long, permissions: PermissionStatus, notify: (String) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings = state.settings

    fun saveSettings(draft: Settings, okMessage: String) {
        scope.launch {
            when (val r = Graph.engine.saveSettings(draft)) {
                is SaveSettingsResult.Ok -> notify(if (r.settings.pendingCooldown != null) "已记录,等 ${formatMinutes(settings.cooldownMin)} 后才会缩短" else okMessage)
                is SaveSettingsResult.Fail -> notify(errorText(r.error))
            }
        }
    }

    // 打开通知开关时,Android 13 以上还要用户授权通知权限
    val requestNotification = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) notify("没有通知权限,目标不在前台时收不到询问")
    }

    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val ok = runCatching {
                val json = Graph.engine.exportData()
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { it.write(json.toByteArray(Charsets.UTF_8)) } ?: error("无法写入")
                }
            }.isSuccess
            notify(if (ok) "已导出" else "导出失败")
        }
    }

    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val text = runCatching {
                withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) } }
            }.getOrNull()
            if (text == null) return@launch notify("读取文件失败")
            when (val r = Graph.engine.importData(text)) {
                is ImportResult.Ok -> notify("已导入 ${r.rules} 条规则、${r.sessions} 条记录")
                is ImportResult.Fail -> notify(errorText(r.error))
            }
        }
    }

    val options = (COOLDOWN_POOL + settings.cooldownMin).distinct().sorted()

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PermissionPanel(permissions)

        Panel {
            Text("放宽限制的冷静期", style = MaterialTheme.typography.titleMedium)
            Text(
                "收紧规则(更短时长、更长锁定等)立即生效;放宽规则(停用、删除、加长时长等)要等冷静期过后才生效,防止冲动时直接改掉。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            ChipChoice(options, settings.cooldownMin, { if (it == 0) "无冷静期" else formatMinutes(it) }, { saveSettings(settings.copy(cooldownMin = it), "已保存") })
            settings.pendingCooldown?.let {
                Banner("冷静期将缩短为 ${if (it.value == 0) "无" else formatMinutes(it.value)},${formatCountdown(it.effectiveAt - now)} 后生效。", Tone.WARN)
            }
        }

        Panel {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("通知提醒", style = MaterialTheme.typography.titleMedium)
                    Text(
                        "目标询问时,如果你不在目标应用里,用系统通知提醒你。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Switch(
                    colors = focusSwitchColors(),
                    checked = settings.notificationsEnabled,
                    onCheckedChange = { on ->
                        saveSettings(settings.copy(notificationsEnabled = on), "已保存")
                        if (on && Build.VERSION.SDK_INT >= 33 && !permissions.notifications) {
                            requestNotification.launch(Manifest.permission.POST_NOTIFICATIONS)
                        }
                    },
                )
            }
        }

        Panel {
            Text("备份与迁移", style = MaterialTheme.typography.titleMedium)
            Text(
                "规则和历史记录只保存在本机。可以导出成文件,换手机或在 Chrome 插件里导入,格式互通。导入的放宽改动同样要经过冷静期。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { exporter.launch("focus-gate-${LocalDate.now()}.json") }) { Text("导出数据") }
                OutlinedButton(onClick = { importer.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) }) { Text("导入数据") }
            }
        }

        Panel {
            Text("关于限制", style = MaterialTheme.typography.titleMedium)
            Text(
                "· 这是自我约束工具,不是家长控制:在系统设置里关掉无障碍服务、强行停止或卸载本应用,守门就会失效。\n" +
                    "· 到期拦截依赖准点唤醒,各厂商的省电策略可能让它晚几秒到几十秒。\n" +
                    "· 只在你从桌面或其他应用切到目标应用时守门;已经停留在目标应用里时不会重复打断。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
