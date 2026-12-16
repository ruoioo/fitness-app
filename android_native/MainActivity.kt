package com.local.fitness.fitness_offline

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val SOUND_CHANNEL = "com.local.fitness/sound"
    private val NOTIF_CHANNEL = "com.local.fitness/notifications"
    private val BACKUP_CHANNEL = "com.local.fitness/backup"

    private val TIMER_CHANNEL_ID = "sumday_timer"
    private val ALERT_CHANNEL_ID = "sumday_alert"
    private val NOTIF_ID = 2001
    private val PICK_FILE_REQUEST = 3001

    private var hasRequestedPermission = false
    private var pendingBackupResult: MethodChannel.Result? = null

    private val nativeTimerHandler = Handler(Looper.getMainLooper())
    private var lastBeeped3MinStartMs: Long = -1L
    private var lastBeeped4MinStartMs: Long = -1L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        createNotificationChannels()
        requestNotifPermission()

        // 1. Sound Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SOUND_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "playTone") {
                val toneType = call.argument<Int>("tone") ?: 0
                val volume = call.argument<Double>("volume") ?: 1.0
                try {
                    playSound(toneType, volume)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("SOUND_ERROR", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }

        // 2. Notification Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIF_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    hasRequestedPermission = false
                    requestNotifPermission()
                    result.success(true)
                }
                "showTimer" -> {
                    val title = call.argument<String>("title") ?: "Sumday \u2022 \u041e\u0442\u0434\u044b\u0445"
                    val text = call.argument<String>("text") ?: ""
                    val startMs = (call.argument<Number>("startMs")?.toLong()) ?: System.currentTimeMillis()
                    val exercise = call.argument<String>("exercise") ?: "\u041f\u043e\u0434\u0445\u043e\u0434"
                    val tone = call.argument<Int>("tone") ?: 3
                    val volume = call.argument<Double>("volume") ?: 0.8
                    val isAlert = call.argument<Boolean>("isAlert") ?: false
                    val soundEnabled = call.argument<Boolean>("soundEnabled") ?: true

                    startNativeRestTimer(title, text, startMs, exercise, tone, volume, isAlert, soundEnabled)
                    result.success(true)
                }
                "cancelTimer" -> {
                    stopNativeRestTimer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 3. Backup Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BACKUP_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToDownloads" -> {
                    val content = call.argument<String>("content") ?: ""
                    val fileName = call.argument<String>("fileName") ?: "sumday_backup.json"
                    try {
                        val path = saveToMediaStoreDownloads(fileName, content)
                        result.success(path)
                    } catch (e: Exception) {
                        result.error("SAVE_ERROR", e.message, null)
                    }
                }
                "readFromDownloads" -> {
                    val fileName = call.argument<String>("fileName") ?: "sumday_backup.json"
                    try {
                        val content = readFromMediaStoreDownloads(fileName)
                        result.success(content)
                    } catch (e: Exception) {
                        result.error("READ_ERROR", e.message, null)
                    }
                }
                "pickFile" -> {
                    try {
                        pendingBackupResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "application/octet-stream"))
                        }
                        startActivityForResult(intent, PICK_FILE_REQUEST)
                    } catch (e: Exception) {
                        pendingBackupResult = null
                        result.error("PICK_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startNativeRestTimer(
        title: String,
        text: String,
        startMs: Long,
        exercise: String,
        tone: Int,
        volume: Double,
        isAlert: Boolean,
        soundEnabled: Boolean
    ) {
        val now = System.currentTimeMillis()
        val elapsedSec = ((now - startMs) / 1000).toInt()

        // If alert arrived via foreground/resume transition, ensure sound fires strictly once per phase
        if (isAlert) {
            if (elapsedSec in 180..239 && lastBeeped3MinStartMs != startMs) {
                lastBeeped3MinStartMs = startMs
                if (soundEnabled) playSound(tone, volume)
            } else if (elapsedSec in 240..299 && lastBeeped4MinStartMs != startMs) {
                lastBeeped4MinStartMs = startMs
                if (soundEnabled) playSound(tone, volume)
            }
        }

        updateNotification(title, text, startMs, isAlert)

        nativeTimerHandler.removeCallbacksAndMessages(null)

        val delayTo3Min = (180 - elapsedSec) * 1000L
        val delayTo4Min = (240 - elapsedSec) * 1000L
        val delayTo5Min = (300 - elapsedSec) * 1000L

        if (delayTo3Min > 0) {
            nativeTimerHandler.postDelayed({
                if (lastBeeped3MinStartMs != startMs) {
                    lastBeeped3MinStartMs = startMs
                    if (soundEnabled) playSound(tone, volume)
                    updateNotification(
                        "\uD83D\uDD14 \u041f\u043e\u0440\u0430 \u043d\u0430 \u043f\u043e\u0434\u0445\u043e\u0434! ($exercise)",
                        "\u041f\u0440\u043e\u0448\u043b\u043e 3 \u043c\u0438\u043d \u2022 \u041d\u0430\u0436\u043c\u0438, \u0447\u0442\u043e\u0431\u044b \u043e\u0442\u043a\u0440\u044b\u0442\u044c Sumday",
                        startMs,
                        true
                    )
                }
            }, delayTo3Min)
        }

        if (delayTo4Min > 0) {
            nativeTimerHandler.postDelayed({
                if (lastBeeped4MinStartMs != startMs) {
                    lastBeeped4MinStartMs = startMs
                    if (soundEnabled) playSound(tone, volume)
                    updateNotification(
                        "\uD83D\uDD14 \u041f\u043e\u0440\u0430 \u043d\u0430 \u043f\u043e\u0434\u0445\u043e\u0434! ($exercise)",
                        "\u041f\u0440\u043e\u0448\u043b\u043e 4 \u043c\u0438\u043d (\u043f\u043e\u0432\u0442\u043e\u0440) \u2022 \u041d\u0430\u0436\u043c\u0438, \u0447\u0442\u043e\u0431\u044b \u043e\u0442\u043a\u0440\u044b\u0442\u044c",
                        startMs,
                        true
                    )
                }
            }, delayTo4Min)
        }

        if (delayTo5Min > 0) {
            nativeTimerHandler.postDelayed({
                cancelNotification()
            }, delayTo5Min)
        }
    }

    private fun stopNativeRestTimer() {
        nativeTimerHandler.removeCallbacksAndMessages(null)
        cancelNotification()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PICK_FILE_REQUEST) {
            val res = pendingBackupResult
            pendingBackupResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                try {
                    val uri = data.data!!
                    contentResolver.openInputStream(uri)?.use { stream ->
                        val text = stream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                        res?.success(text)
                    } ?: res?.error("FILE_NULL", "Cannot open stream", null)
                } catch (e: Exception) {
                    res?.error("READ_ERROR", e.message, null)
                }
            } else {
                res?.success(null)
            }
        }
    }

    private fun requestNotifPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                if (!hasRequestedPermission) {
                    hasRequestedPermission = true
                    requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 101)
                }
            }
        }
    }

    private fun playSound(toneType: Int, volume: Double) {
        val volInt = (volume * 100).toInt().coerceIn(10, 100)

        // Haptic feedback (double pulse)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vm.defaultVibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 180, 100, 220), -1))
            } else {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 180, 100, 220), -1))
                } else {
                    @Suppress("DEPRECATION")
                    v.vibrate(longArrayOf(0, 180, 100, 220), -1)
                }
            }
        } catch (_: Exception) {}

        // Audio playback via STREAM_MUSIC
        try {
            val toneGen = ToneGenerator(AudioManager.STREAM_MUSIC, volInt)
            when (toneType) {
                0 -> {
                    toneGen.startTone(ToneGenerator.TONE_PROP_BEEP, 400)
                }
                1 -> {
                    toneGen.startTone(ToneGenerator.TONE_PROP_ACK, 450)
                }
                2 -> {
                    toneGen.startTone(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 500)
                }
                3 -> {
                    Thread {
                        try {
                            val tg = ToneGenerator(AudioManager.STREAM_MUSIC, volInt)
                            tg.startTone(ToneGenerator.TONE_PROP_BEEP, 180)
                            Thread.sleep(120)
                            tg.startTone(ToneGenerator.TONE_PROP_ACK, 320)
                        } catch (_: Exception) {}
                    }.start()
                }
                else -> {
                    toneGen.startTone(ToneGenerator.TONE_PROP_BEEP, 400)
                }
            }
        } catch (_: Exception) {}
    }

    private fun createNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            val timerChannel = NotificationChannel(
                TIMER_CHANNEL_ID,
                "Sumday \u0422\u0430\u0439\u043c\u0435\u0440 \u043e\u0442\u0434\u044b\u0445\u0430",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "\u0421\u0435\u043a\u0443\u043d\u0434\u043e\u043c\u0435\u0440 \u0438 \u043f\u0440\u043e\u0433\u0440\u0435\u0441\u0441 \u043e\u0442\u0434\u044b\u0445\u0430"
                setShowBadge(false)
                enableVibration(false)
            }

            val alertChannel = NotificationChannel(
                ALERT_CHANNEL_ID,
                "Sumday \u0421\u0438\u0433\u043d\u0430\u043b: \u041f\u043e\u0440\u0430 \u043d\u0430 \u043f\u043e\u0434\u0445\u043e\u0434",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "\u0421\u0438\u0433\u043d\u0430\u043b \u043e \u0433\u043e\u0442\u043e\u0432\u043d\u043e\u0441\u0442\u0438 \u043a \u0441\u043b\u0435\u0434\u0443\u044e\u0449\u0435\u043c\u0443 \u043f\u043e\u0434\u0445\u043e\u0434\u0443"
                setShowBadge(true)
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 250, 120, 300)
            }

            nm.createNotificationChannel(timerChannel)
            nm.createNotificationChannel(alertChannel)
        }
    }

    private fun updateNotification(title: String, text: String, startMs: Long, isAlert: Boolean) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = if (isAlert) ALERT_CHANNEL_ID else TIMER_CHANNEL_ID

        val iconId = applicationContext.resources.getIdentifier("ic_launcher", "mipmap", packageName)
        val validIcon = if (iconId != 0) iconId else android.R.drawable.ic_dialog_info

        // PendingIntent so tapping the notification opens/resumes Sumday immediately
        val launchIntent = (packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(validIcon)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setWhen(startMs)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(false)
            .setOngoing(!isAlert)
            .setAutoCancel(isAlert)
            .setOnlyAlertOnce(!isAlert)
            .setPriority(if (isAlert) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW)

        nm.notify(NOTIF_ID, builder.build())
    }

    private fun cancelNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NOTIF_ID)
    }

    private fun saveToMediaStoreDownloads(fileName: String, content: String): String {
        try {
            val localFile = File(filesDir, fileName)
            localFile.writeText(content, Charsets.UTF_8)
        } catch (_: Exception) {}

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            try {
                val uri = MediaStore.Downloads.EXTERNAL_CONTENT_URI
                resolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), "${MediaStore.MediaColumns.DISPLAY_NAME} = ?", arrayOf(fileName), null)?.use { cursor ->
                    val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(idCol)
                        resolver.delete(ContentUris.withAppendedId(uri, id), null, null)
                    }
                }
            } catch (_: Exception) {}

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/json")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            }
            val insertUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw Exception("Cannot create file in MediaStore.Downloads")
            resolver.openOutputStream(insertUri)?.use { os ->
                os.write(content.toByteArray(Charsets.UTF_8))
                os.flush()
            }
            return "/storage/emulated/0/Download/$fileName"
        } else {
            val downloadDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            if (!downloadDir.exists()) downloadDir.mkdirs()
            val file = File(downloadDir, fileName)
            file.writeText(content, Charsets.UTF_8)
            return file.absolutePath
        }
    }

    private fun readFromMediaStoreDownloads(fileName: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val uri = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            resolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), "${MediaStore.MediaColumns.DISPLAY_NAME} = ?", arrayOf(fileName), null)?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                if (cursor.moveToLast()) {
                    val id = cursor.getLong(idCol)
                    val itemUri = ContentUris.withAppendedId(uri, id)
                    resolver.openInputStream(itemUri)?.use { stream ->
                        return stream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                    }
                }
            }
        }
        
        val candidates = listOf(
            File("/storage/emulated/0/Download", fileName),
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), fileName),
            File(filesDir, fileName)
        )
        for (f in candidates) {
            if (f.exists() && f.canRead()) {
                val t = f.readText(Charsets.UTF_8)
                if (t.isNotEmpty()) return t
            }
        }
        throw Exception("File $fileName not found")
    }
}
