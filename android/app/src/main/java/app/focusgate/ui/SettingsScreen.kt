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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.Settings
import app.focusgate.data.AppState
import app.focusgate.engine.ImportResult
import app.focusgate.engine.SaveSettingsResult
import app.focusgate.platform.AccessibilityHealth
import app.focusgate.platform.PermissionStatus
import app.focusgate.platform.Permissions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate

/** 字节数的简短写法:B / KB / MB */
private fun formatBytes(bytes: Long): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> "${bytes / 1024} KB"
    else -> String.format(java.util.Locale.US, "%.1f MB", bytes / 1024.0 / 1024.0)
}

/**
 * 设置页:通知开关、数据导入导出、诊断日志、权限与保活指引。
 *
 * state: 当前全部状态
 * permissions: 权限状态
 * accessibility: 无障碍服务的运行状态
 * notify: 弹出提示
 */
@Composable
fun SettingsScreen(
    state: AppState,
    permissions: PermissionStatus,
    accessibility: AccessibilityHealth,
    notify: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings = state.settings
    val savedText = stringResource(R.string.common_saved)

    fun saveSettings(draft: Settings, okMessage: String) {
        scope.launch {
            when (val r = Graph.engine.saveSettings(draft)) {
                is SaveSettingsResult.Ok -> notify(okMessage)
                is SaveSettingsResult.Fail -> notify(errorText(r.error))
            }
        }
    }

    // 打开通知开关时,Android 13 以上还要用户授权通知权限
    val requestNotification = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) notify(Str.get(R.string.settings_notify_denied))
    }

    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val ok = runCatching {
                val json = Graph.engine.exportData()
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { it.write(json.toByteArray(Charsets.UTF_8)) } ?: error(Str.get(R.string.settings_write_failed))
                }
            }.isSuccess
            notify(Str.get(if (ok) R.string.settings_exported else R.string.settings_export_failed))
        }
    }

    // 诊断日志的大小:进入页面、导出或清空后刷新
    var logSizeTick by remember { mutableIntStateOf(0) }
    var logBytes by remember { mutableLongStateOf(0L) }
    LaunchedEffect(logSizeTick) { logBytes = withContext(Dispatchers.IO) { Graph.log.sizeBytes() } }

    val logExporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val ok = runCatching {
                withContext(Dispatchers.IO) {
                    val out = context.contentResolver.openOutputStream(uri) ?: error(Str.get(R.string.settings_write_failed))
                    out.use { Graph.log.exportTo(it) }
                }
            }.isSuccess
            notify(Str.get(if (ok) R.string.settings_log_exported else R.string.settings_log_export_failed))
        }
    }

    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val text = runCatching {
                withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) } }
            }.getOrNull()
            if (text == null) return@launch notify(Str.get(R.string.settings_read_failed))
            when (val r = Graph.engine.importData(text)) {
                is ImportResult.Ok -> notify(Str.get(R.string.settings_imported, r.rules, r.sessions))
                is ImportResult.Fail -> notify(errorText(r.error))
            }
        }
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PermissionPanel(permissions, accessibility)

        Panel {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(R.string.settings_notify_title), style = MaterialTheme.typography.titleMedium)
                    Text(
                        stringResource(R.string.settings_notify_body),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Switch(
                    colors = focusSwitchColors(),
                    checked = settings.notificationsEnabled,
                    onCheckedChange = { on ->
                        saveSettings(settings.copy(notificationsEnabled = on), savedText)
                        if (on && Build.VERSION.SDK_INT >= 33 && !permissions.notifications) {
                            requestNotification.launch(Manifest.permission.POST_NOTIFICATIONS)
                        }
                    },
                )
            }
        }

        Panel {
            Text(stringResource(R.string.settings_language_title), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.settings_language_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            // Android 13 以上可以单独给本应用选语言;更低版本只能跟随系统
            if (Build.VERSION.SDK_INT >= 33) {
                OutlinedButton(onClick = { Permissions.open(context, Permissions.appLocaleSettings(context)) }) {
                    Text(stringResource(R.string.settings_language_open))
                }
            }
        }

        Panel {
            Text(stringResource(R.string.settings_backup_title), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.settings_backup_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { exporter.launch("attention-${LocalDate.now()}.json") }) { Text(stringResource(R.string.settings_export)) }
                OutlinedButton(onClick = { importer.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) }) { Text(stringResource(R.string.settings_import)) }
            }
        }

        Panel {
            Text(stringResource(R.string.settings_log_title), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.settings_log_body, formatBytes(logBytes)),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { logExporter.launch("attention-log-${LocalDate.now()}.txt") }) { Text(stringResource(R.string.settings_log_export)) }
                val clearedText = stringResource(R.string.settings_log_cleared)
                OutlinedButton(
                    onClick = {
                        scope.launch {
                            withContext(Dispatchers.IO) { Graph.log.clear() }
                            logSizeTick++
                            notify(clearedText)
                        }
                    },
                ) { Text(stringResource(R.string.settings_log_clear)) }
            }
        }

        Panel {
            Text(stringResource(R.string.settings_limits_title), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.settings_limits_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
