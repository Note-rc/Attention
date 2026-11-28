package app.focusgate.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.focusgate.R
import app.focusgate.detect.AccessibilityForegroundDetector
import app.focusgate.platform.ACCESSIBILITY_BIND_GRACE_MS
import app.focusgate.platform.AccessibilityHealth
import app.focusgate.platform.PermissionStatus
import app.focusgate.platform.Permissions
import app.focusgate.platform.accessibilityHealth
import kotlinx.coroutines.delay

/** 权限状态:从系统设置页回来(ON_RESUME)时重新读取,无障碍服务连上或掉线时也马上刷新 */
@Composable
fun rememberPermissionStatus(): State<PermissionStatus> {
    val context = LocalContext.current
    val connected by AccessibilityForegroundDetector.available.collectAsStateWithLifecycle()
    val status = remember { mutableStateOf(Permissions.read(context)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { status.value = Permissions.read(context) }
    LaunchedEffect(connected) { status.value = Permissions.read(context) }
    return status
}

/**
 * 无障碍服务的运行状态。设置里的开关开着不等于服务在运行:进程被系统清理后服务会掉线,
 * 而且系统不会自己重新拉起它,开关却一直显示开着。所以要同时看服务有没有真正连上。
 * 刚开启或刚启动进程时绑定需要一点时间,等满宽限期还没连上才算停摆,避免一闪而过的误报。
 */
@Composable
fun rememberAccessibilityHealth(status: PermissionStatus): AccessibilityHealth {
    var waitedMs by remember { mutableLongStateOf(0L) }
    val waiting = status.accessibility && !status.accessibilityConnected
    LaunchedEffect(waiting) {
        waitedMs = 0
        if (!waiting) return@LaunchedEffect
        delay(ACCESSIBILITY_BIND_GRACE_MS)
        waitedMs = ACCESSIBILITY_BIND_GRACE_MS
    }
    return accessibilityHealth(status.accessibility, status.accessibilityConnected, waitedMs)
}

/**
 * 一行权限:名称、说明、状态,没开时带“去开启”按钮
 * badgeText: 状态徽章的文字,为空时按 granted 显示“已开启 / 未开启”
 */
@Composable
private fun PermissionRow(
    title: String,
    required: Boolean,
    description: String,
    granted: Boolean,
    actionLabel: String,
    onAction: () -> Unit,
    badgeText: String? = null,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            if (required && !granted) Badge(stringResource(R.string.perm_required), Tone.DANGER)
            Badge(badgeText ?: stringResource(if (granted) R.string.perm_on else R.string.perm_off), if (granted) Tone.OK else Tone.WARN)
        }
        Text(description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (!granted) OutlinedButton(onClick = onAction) { Text(actionLabel) }
    }
}

/**
 * 权限与保活面板:列出每项权限的状态和开启入口,以及系统相关的保活设置指引。
 * 这些都是系统设置,应用无法替用户打开,只能引导过去;回到应用后状态会自动刷新。
 *
 * status: 权限状态
 * accessibility: 无障碍服务的运行状态,开关开着但服务没连上时要提示重新开启
 */
@Composable
fun PermissionPanel(status: PermissionStatus, accessibility: AccessibilityHealth) {
    val context = LocalContext.current
    // 系统通知权限弹窗被拒绝后不会再弹,第二次起直接去通知设置页
    var notificationDenied by remember { mutableStateOf(false) }
    val requestNotification = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) notificationDenied = true
    }

    Panel {
        Text(stringResource(R.string.perm_title), style = MaterialTheme.typography.titleMedium)

        val stalled = accessibility == AccessibilityHealth.STALLED
        PermissionRow(
            title = stringResource(R.string.perm_a11y_title),
            required = true,
            description = stringResource(if (stalled) R.string.perm_a11y_stalled_desc else R.string.perm_a11y_desc),
            // 启动中算已开启,避免刚开启或刚打开应用时闪出“未开启”
            granted = accessibility == AccessibilityHealth.RUNNING || accessibility == AccessibilityHealth.STARTING,
            actionLabel = stringResource(if (stalled) R.string.perm_reopen else R.string.perm_open),
            onAction = { Permissions.open(context, Permissions.accessibilitySettings()) },
            badgeText = if (stalled) stringResource(R.string.perm_not_running) else null,
        )
        if (!status.accessibility && Build.VERSION.SDK_INT >= 33) {
            Text(
                stringResource(R.string.perm_restricted_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedButton(onClick = { Permissions.open(context, Permissions.appDetails(context)) }) { Text(stringResource(R.string.perm_open_app_info)) }
        }
        HorizontalDivider()

        PermissionRow(
            title = stringResource(R.string.perm_notif_title),
            required = false,
            description = stringResource(R.string.perm_notif_desc),
            granted = status.notifications,
            actionLabel = stringResource(R.string.perm_open),
            onAction = {
                if (Build.VERSION.SDK_INT >= 33 && !notificationDenied) {
                    requestNotification.launch(Manifest.permission.POST_NOTIFICATIONS)
                } else {
                    Permissions.open(context, Permissions.notificationSettings(context))
                }
            },
        )
        HorizontalDivider()

        if (Build.VERSION.SDK_INT in 31..32) {
            PermissionRow(
                title = stringResource(R.string.perm_exact_title),
                required = false,
                description = stringResource(R.string.perm_exact_desc),
                granted = status.exactAlarm,
                actionLabel = stringResource(R.string.perm_open),
                onAction = { Permissions.open(context, Permissions.exactAlarmSettings(context)) },
            )
            HorizontalDivider()
        }

        PermissionRow(
            title = stringResource(R.string.perm_battery_title),
            required = false,
            description = stringResource(R.string.perm_battery_desc),
            granted = status.batteryUnrestricted,
            actionLabel = stringResource(R.string.perm_set),
            onAction = { Permissions.open(context, Permissions.batterySettings()) },
        )
        HorizontalDivider()

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(stringResource(R.string.perm_keepalive_title), style = MaterialTheme.typography.titleSmall)
            Text(
                stringResource(R.string.perm_keepalive_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedButton(onClick = { Permissions.open(context, Permissions.appDetails(context)) }, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.perm_open_app_info_page))
            }
        }
    }
}
