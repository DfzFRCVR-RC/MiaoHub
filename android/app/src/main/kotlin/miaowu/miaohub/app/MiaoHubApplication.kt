package miaowu.miaohub.app

import android.app.Application
import android.os.Build
import miaowu.miaohub.app.background.BackgroundRuntime
import miaowu.miaohub.app.workspace.WorkspacePlugin
import miaowu.miaohub.app.scheduled.ScheduledTasks
import miaowu.miaohub.app.input.CursorAnchorPlugin
import miaowu.miaohub.app.input.NativeMessageInputPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/** One Dart isolate and database owner per process, independent of its UI. */
class MiaoHubApplication : Application() {
    val safeLaunch = SafeLaunchShortcut()
    val backgroundRuntime by lazy { BackgroundRuntime(this) }
    val scheduledTasks by lazy { ScheduledTasks(this) }
    val workspace by lazy { WorkspacePlugin(this) }
    val deviceTools by lazy { DeviceLocalToolsHandler(this) }
    internal lateinit var cursorAnchors: CursorAnchorPlugin
        private set
    lateinit var messageInput: NativeMessageInputPlugin
        private set

    private val engineHolder = lazy {
        // Android 11's OpenGL Impeller path exceeds a 120 Hz frame with live
        // glass on the tested device; Skia keeps the same blur below that budget.
        // Configure the shared engine here, since Activity launch flags do not
        // reach an engine supplied by provideFlutterEngine.
        val engineArgs = if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.R) {
            arrayOf("--enable-impeller=false")
        } else {
            null
        }
        FlutterEngine(this, engineArgs).also { engine ->
            val messenger = engine.dartExecutor.binaryMessenger
            safeLaunch.configure(messenger)
            cursorAnchors = CursorAnchorPlugin(messenger)
            messageInput = NativeMessageInputPlugin(this, messenger, cursorAnchors)
            backgroundRuntime.configure(messenger)
            scheduledTasks.configure(messenger)
            workspace.configure(messenger)
            deviceTools.configure(messenger)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
    }

    val hasEngine get() = engineHolder.isInitialized()
    val engine: FlutterEngine get() = engineHolder.value
}
