package net.meshmapper.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.maplibre.android.offline.OfflineManager
import org.maplibre.android.offline.OfflineRegion
import org.maplibre.android.offline.OfflineRegionStatus
import java.io.File

class MainActivity : FlutterActivity() {
    private var carReader: WardriveCarService.Reader? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (WardriveCarService.reader === carReader) WardriveCarService.reader = null
        carReader = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private var usbService: MeshMapperUsbService? = null
    private var networkService: MeshMapperNetworkService? = null
    private var altitudeService: MeshMapperAltitudeService? = null
    private var sessionServiceChannel: SessionServiceChannel? = null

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
        val car = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshmapper/car")
        carReader = WardriveCarService.Reader { action, args, reply ->
            car.invokeMethod(action, args, object : MethodChannel.Result {
                override fun success(result: Any?) = reply.accept(result)
                override fun error(code: String, message: String?, details: Any?) = reply.accept(null)
                override fun notImplemented() = reply.accept(null)
            })
        }
        WardriveCarService.reader = carReader
        InstallationChannel.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        usbService = MeshMapperUsbService(this)
        usbService!!.configureFlutterEngine(flutterEngine)

        networkService = MeshMapperNetworkService(applicationContext)
        networkService!!.configureFlutterEngine(flutterEngine)
        altitudeService = MeshMapperAltitudeService(applicationContext)
        altitudeService!!.configureFlutterEngine(flutterEngine)
        sessionServiceChannel = SessionServiceChannel(applicationContext)
        sessionServiceChannel!!.configureFlutterEngine(flutterEngine)

        // MapLibre tile cache management. Mirrors AppDelegate.swift's iOS
        // implementation. Called from Dart's TileCacheService by the Offline
        // Maps screen's Tile Cache card.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshmapper/tile_cache")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCacheSize" -> {
                        val dbFile = File(applicationContext.getDatabasePath("mbgl-offline.db").absolutePath)
                        result.success(if (dbFile.exists()) dbFile.length() else 0L)
                    }
                    "getRegionSizes" -> {
                        getRegionSizes(result)
                    }
                    "clearAmbientCache" -> {
                        OfflineManager.getInstance(applicationContext).clearAmbientCache(
                            object : OfflineManager.FileSourceCallback {
                                override fun onSuccess() = result.success(null)
                                override fun onError(message: String) =
                                    result.error("clear_failed", message, null)
                            }
                        )
                    }
                    "invalidateAmbientCache" -> {
                        OfflineManager.getInstance(applicationContext).invalidateAmbientCache(
                            object : OfflineManager.FileSourceCallback {
                                override fun onSuccess() = result.success(null)
                                override fun onError(message: String) =
                                    result.error("invalidate_failed", message, null)
                            }
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Per-region downloaded byte counts, keyed by OfflineRegion.getID() which
    /// is the same long ID the maplibre_gl plugin returns to Dart. Reads each
    /// region's completedResourceSize (the tile+resource byte total for that
    /// region as tracked by the SDK). Responds on the main thread with a
    /// Map<Long, Long> over the platform channel.
    private fun getRegionSizes(result: MethodChannel.Result) {
        OfflineManager.getInstance(applicationContext).listOfflineRegions(
            object : OfflineManager.ListOfflineRegionsCallback {
                override fun onList(regions: Array<OfflineRegion>?) {
                    val list = regions ?: emptyArray()
                    if (list.isEmpty()) {
                        result.success(HashMap<Long, Long>())
                        return
                    }
                    val sizes = HashMap<Long, Long>()
                    var remaining = list.size
                    for (region in list) {
                        region.getStatus(object : OfflineRegion.OfflineRegionStatusCallback {
                            override fun onStatus(status: OfflineRegionStatus?) {
                                if (status != null) {
                                    sizes[region.id] = status.completedResourceSize
                                }
                                remaining -= 1
                                if (remaining == 0) {
                                    result.success(sizes)
                                }
                            }
                            override fun onError(error: String?) {
                                remaining -= 1
                                if (remaining == 0) {
                                    result.success(sizes)
                                }
                            }
                        })
                    }
                }
                override fun onError(error: String) {
                    result.error("region_sizes_failed", error, null)
                }
            }
        )
    }

    override fun onDestroy() {
        // Back on the root screen finishes the activity and destroys its
        // engine without removing the task, so stopWithTask never fires
        // there. With the engine gone nothing drives the radio session, so
        // the session service stops with it.
        if (!isChangingConfigurations) sessionServiceChannel?.stop()
        usbService?.dispose()
        networkService?.dispose()
        super.onDestroy()
    }
}
