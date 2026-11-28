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
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.focusgate.platform.PermissionStatus
import app.focusgate.platform.Permissions

/** 权限状态:从系统设置页回来(ON_RESUME)时重新读取 */
@Composable
fun rememberPermissionStatus(): State<PermissionStatus> {
    val context = LocalContext.current
    val status = remember { mutableStateOf(Permissions.read(context)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { status.value = Permissions.read(context) }
    return status
}

/** 一行权限:名称、说明、状态,没开时带“去开启”按钮 */
@Composable
private fun PermissionRow(
    title: String,
    required: Boolean,
    description: String,
    granted: Boolean,
    actionLabel: String,
    onAction: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            if (required && !granted) Badge("必需", Tone.DANGER)
            Badge(if (granted) "已开启" else "未开启", if (granted) Tone.OK else Tone.WARN)
        }
        Text(description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (!granted) OutlinedButton(onClick = onAction) { Text(actionLabel) }
    }
}

/**
 * 权限与保活面板:列出每项权限的状态和开启入口,以及系统相关的保活设置指引。
 * 这些都是系统设置,应用无法替用户打开,只能引导过去;回到应用后状态会自动刷新。
 */
@Composable
fun PermissionPanel(status: PermissionStatus) {
    val context = LocalContext.current
    // 系统通知权限弹窗被拒绝后不会再弹,第二次起直接去通知设置页
    var notificationDenied by remember { mutableStateOf(false) }
    val requestNotification = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) notificationDenied = true
    }

    Panel {
        Text("权限与保活", style = MaterialTheme.typography.titleMedium)

        PermissionRow(
            title = "无障碍服务",
            required = true,
            description = "用来发现你打开了哪个应用,并在它上方显示倒计时和询问。只监听应用切换,不读取屏幕内容。",
            granted = status.accessibility,
            actionLabel = "去开启",
            onAction = { Permissions.open(context, Permissions.accessibilitySettings()) },
        )
        if (!status.accessibility && Build.VERSION.SDK_INT >= 33) {
            Text(
                "如果开关是灰色的、点不开:先到「应用信息」页,点右上角 ⋮ 菜单,选「允许受限制的设置」,再回来开启。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedButton(onClick = { Permissions.open(context, Permissions.appDetails(context)) }) { Text("打开应用信息") }
        }
        HorizontalDivider()

        PermissionRow(
            title = "通知",
            required = false,
            description = "目标不在前台时,用通知问你“完成了吗”。没有它,切走之后就收不到询问。",
            granted = status.notifications,
            actionLabel = "去开启",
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
                title = "准点提醒",
                required = false,
                description = "允许设置精确闹钟,时间到了才能准点拦截。",
                granted = status.exactAlarm,
                actionLabel = "去开启",
                onAction = { Permissions.open(context, Permissions.exactAlarmSettings(context)) },
            )
            HorizontalDivider()
        }

        PermissionRow(
            title = "电池不受限制",
            required = false,
            description = "省电策略会回收后台进程,守门就会失灵。把本应用设为“不受限制”或“不优化”。",
            granted = status.batteryUnrestricted,
            actionLabel = "去设置",
            onAction = { Permissions.open(context, Permissions.batterySettings()) },
        )
        HorizontalDivider()

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("让守门人一直在后台", style = MaterialTheme.typography.titleSmall)
            Text(
                "小米、华为、OPPO、vivo、荣耀等手机的系统管家会在后台悄悄关掉应用,建议都设置一下:\n" +
                    "· 允许自启动、允许后台运行(在应用信息的“省电 / 电池 / 自启动”里)\n" +
                    "· 小米:再打开“后台弹出界面”,否则守门页弹不出来\n" +
                    "· 在最近任务里长按或下拉本应用的卡片,选“锁定”,一键清理时就不会被关掉\n" +
                    "· 如果系统把无障碍服务自动关了,回到这里重新开启即可",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedButton(onClick = { Permissions.open(context, Permissions.appDetails(context)) }, modifier = Modifier.fillMaxWidth()) {
                Text("打开应用信息页")
            }
        }
    }
}
