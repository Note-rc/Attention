package app.focusgate.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.platform.AppInfo
import app.focusgate.platform.InstalledApps
import app.focusgate.platform.splitSuggested
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * 应用选择器:列出能从桌面启动的应用,多选。
 * 桌面、设置、拨号、输入法和本应用不会出现在列表里(守门它们可能把自己锁在外面);
 * 已经属于别的规则的应用显示为不可选,避免同一个应用被两条规则争抢。
 *
 * initial: 打开时已选中的包名
 * ownedByOthers: 已被其他规则占用的包名 -> 规则名称
 * onCancel: 放弃选择
 * onDone: 确认选择,selected 是最终选中的包名,labels 是列表里已知的应用名称
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppPickerScreen(
    initial: List<String>,
    ownedByOthers: Map<String, String>,
    onCancel: () -> Unit,
    onDone: (selected: Set<String>, labels: Map<String, String>) -> Unit,
) {
    val context = LocalContext.current
    val apps by produceState<List<AppInfo>?>(null) {
        value = withContext(Dispatchers.IO) { InstalledApps.launchable(context, Graph.protectedPackages) }
    }
    var query by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf(initial) }
    BackHandler(onBack = onCancel)

    Column(Modifier.fillMaxSize().imePadding()) {
        TopAppBar(
            title = { Text(stringResource(R.string.picker_title)) },
            navigationIcon = { IconButton(onClick = onCancel) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.common_back)) } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
        )

        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            singleLine = true,
            placeholder = { Text(stringResource(R.string.picker_search)) },
            leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
            shape = CircleShape,
            colors = focusFieldColors(),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        )
        Text(
            stringResource(R.string.picker_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )

        val list = apps
        if (list == null) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        } else {
            val trimmed = query.trim()
            val searching = trimmed.isNotEmpty()
            val shown = list.filter { !searching || it.label.contains(trimmed, ignoreCase = true) || it.packageName.contains(trimmed, ignoreCase = true) }
            // 没搜索时,常用应用(B 站、知乎等)单独排在最前面,省得在长列表里翻
            val (suggested, rest) = if (searching) emptyList<AppInfo>() to shown else splitSuggested(shown)
            val toggle = { packageName: String, checked: Boolean ->
                selected = if (checked) selected - packageName else selected + packageName
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
                if (suggested.isNotEmpty()) {
                    item(key = "title-suggested") { PickerSectionTitle(stringResource(R.string.picker_suggested)) }
                    items(suggested, key = { "s-" + it.packageName }) { app ->
                        AppRow(app, ownedByOthers[app.packageName], app.packageName in selected, toggle)
                    }
                    item(key = "title-all") { PickerSectionTitle(stringResource(R.string.picker_all)) }
                }
                items(rest, key = { "a-" + it.packageName }) { app ->
                    AppRow(app, ownedByOthers[app.packageName], app.packageName in selected, toggle)
                }
                if (shown.isEmpty()) {
                    item {
                        Text(stringResource(R.string.picker_none), modifier = Modifier.fillMaxWidth().padding(24.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }

        Box(Modifier.padding(16.dp)) {
            PrimaryButton(
                text = if (selected.isEmpty()) stringResource(R.string.picker_done) else stringResource(R.string.picker_done_count, selected.size),
                onClick = { onDone(selected.toSet(), apps.orEmpty().associate { it.packageName to it.label }) },
            )
        }
    }
}

@Composable
private fun PickerSectionTitle(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
    )
}

/**
 * 列表里的一行应用:图标、名称、包名(已被别的规则占用时改为提示),右侧是勾选框。
 *
 * app: 应用信息
 * owner: 占用它的规则名称,没有占用时为 null(占用时不可选)
 * checked: 是否已选中
 * onToggle: 点击切换选中,参数是包名和当前是否已选中
 */
@Composable
private fun AppRow(app: AppInfo, owner: String?, checked: Boolean, onToggle: (String, Boolean) -> Unit) {
    val enabled = owner == null
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 8.dp, vertical = 2.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(if (checked) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.55f) else Color.Transparent)
            .clickable(enabled = enabled) { onToggle(app.packageName, checked) }
            .padding(horizontal = 8.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        AppIcon(app.packageName, size = 40.dp)
        Column(Modifier.weight(1f)) {
            Text(app.label, style = MaterialTheme.typography.bodyLarge, color = if (enabled) Color.Unspecified else MaterialTheme.colorScheme.outline)
            Text(
                owner?.let { stringResource(R.string.picker_owned, it) } ?: app.packageName,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Checkbox(checked = checked, onCheckedChange = null, enabled = enabled)
    }
}
