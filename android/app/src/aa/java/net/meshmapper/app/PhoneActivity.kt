package net.meshmapper.app

import androidx.car.app.connection.CarConnection
import androidx.lifecycle.Observer
import io.flutter.plugin.common.EventChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

open class PhoneActivity : FlutterActivity() {
    private val connection by lazy { CarConnection(applicationContext).type }
    private var updates: EventChannel.EventSink? = null
    private val observer = Observer<Int> { type ->
        updates?.success(type == CarConnection.CONNECTION_TYPE_PROJECTION)
    }
    private var channel: EventChannel? = null
    private var carReader: WardriveCarService.Reader? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (WardriveCarService.reader === carReader) WardriveCarService.reader = null
        connection.removeObserver(observer)
        channel?.setStreamHandler(null)
        channel = null
        updates = null
        carReader = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshmapper/places")
            .setMethodCallHandler { call, result ->
                if (call.method != "resolve") {
                    result.notImplemented()
                } else {
                    val query = call.arguments as String
                    val context = applicationContext
                    Thread {
                        val match = runCatching {
                            @Suppress("DEPRECATION")
                            val address = android.location.Geocoder(context)
                                .getFromLocationName(query, 1)?.firstOrNull()
                            address?.let { listOf(it.latitude, it.longitude, it.getAddressLine(0)) }
                        }.getOrNull()
                        runOnUiThread { result.success(match) }
                    }.start()
                }
            }
        // Keep observing while the activity is backgrounded by projection.
        channel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshmapper/projection")
        channel?.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                updates = events
                connection.observeForever(observer)
            }
            override fun onCancel(arguments: Any?) {
                connection.removeObserver(observer)
                updates = null
            }
        })
        val car = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshmapper/car")
        carReader = WardriveCarService.Reader { action, args, reply ->
            car.invokeMethod(action, args, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (action == "planWardrive" && result == true && !hasWindowFocus() && !isFinishing) {
                        // Reuse the current engine. Android may keep the task in
                        // the background until the user opens or unlocks the phone.
                        runCatching {
                            startActivity(android.content.Intent(this@PhoneActivity, this@PhoneActivity.javaClass)
                                .addFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                    android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP))
                        }
                    }
                    reply.accept(result)
                }
                override fun error(code: String, message: String?, details: Any?) = reply.accept(null)
                override fun notImplemented() = reply.accept(null)
            })
        }
        WardriveCarService.reader = carReader
    }
}
