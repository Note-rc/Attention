package app.focusgate.data

import app.focusgate.core.FocusJson
import java.io.File

/**
 * 状态持久化。整份状态读写一个 JSON 文件,量级很小(历史会话上限 3000 条),
 * 引擎在内存里缓存,只有状态变化时才落盘。
 */
interface StateStore {
    /** 读取已保存的状态,没有或无法解析时返回 null */
    fun load(): AppState?

    /** 保存状态,必须是原子的:写到一半被杀进程不能留下损坏的文件 */
    fun save(state: AppState)
}

/** 内存存储,用于测试 */
class MemoryStateStore(var saved: AppState? = null) : StateStore {
    var saveCount = 0
        private set

    override fun load(): AppState? = saved

    override fun save(state: AppState) {
        saved = state
        saveCount++
    }
}

/** 文件存储:先写临时文件再改名,读取失败时把坏文件备份为 .corrupt 以便排查 */
class FileStateStore(private val file: File) : StateStore {
    override fun load(): AppState? {
        if (!file.exists()) return null
        return try {
            FocusJson.decodeFromString(AppState.serializer(), file.readText())
        } catch (e: Exception) {
            file.renameTo(File(file.parentFile, file.name + ".corrupt"))
            null
        }
    }

    override fun save(state: AppState) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.writeText(FocusJson.encodeToString(AppState.serializer(), state))
        if (!tmp.renameTo(file)) {
            file.delete()
            check(tmp.renameTo(file)) { "无法写入状态文件 ${file.path}" }
        }
    }
}
