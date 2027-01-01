package com.vyse.cloudstream

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.res.AssetManager
import android.content.res.Resources
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.os.Bundle
import android.util.Log
import java.io.File

/** The app's context as the engine and its extensions see it: the engine's classes and pictures, and folders of its own. */
internal class EngineContext(app: Context, private val classes: ClassLoader, apk: File, private val home: File) : ContextWrapper(app) {
    private val things: Resources = resourcesOf(app, apk)
    private val look: Resources.Theme by lazy { things.newTheme().apply { applyStyle(android.R.style.Theme_DeviceDefault, true) } }

    private fun resourcesOf(app: Context, apk: File): Resources {
        @Suppress("DEPRECATION")
        val info = app.packageManager.getPackageArchiveInfo(apk.path, PackageManager.GET_META_DATA)?.applicationInfo ?: return app.resources
        info.sourceDir = apk.path
        info.publicSourceDir = apk.path
        return runCatching { app.packageManager.getResourcesForApplication(info) }.getOrDefault(app.resources)
    }

    private fun folder(name: String) = File(home, name).apply { mkdirs() }

    override fun getApplicationContext(): Context = this
    override fun getClassLoader(): ClassLoader = classes
    override fun getResources(): Resources = things
    override fun getAssets(): AssetManager = things.assets
    override fun getTheme(): Resources.Theme = look
    override fun getFilesDir(): File = folder("files")
    override fun getCacheDir(): File = folder("cache")
    override fun getCodeCacheDir(): File = folder("code_cache")
    override fun getNoBackupFilesDir(): File = folder("no_backup")
    override fun getDataDir(): File = home
    override fun getDir(name: String, mode: Int): File = folder("app_$name")
    override fun getExternalFilesDir(type: String?): File = folder(if (type == null) "external" else "external/$type")
    override fun getExternalCacheDir(): File = folder("external_cache")
    override fun getFileStreamPath(name: String): File = File(filesDir, name)
    override fun openFileInput(name: String) = getFileStreamPath(name).inputStream()
    override fun openFileOutput(name: String, mode: Int) = java.io.FileOutputStream(getFileStreamPath(name), mode and Context.MODE_APPEND != 0)
    override fun deleteFile(name: String) = getFileStreamPath(name).delete()
    override fun fileList(): Array<String> = filesDir.list() ?: emptyArray()

    // An extension opens no windows here: there is nobody at this process to ask.
    override fun startActivity(intent: Intent?) = refuse(intent)
    override fun startActivity(intent: Intent?, options: Bundle?) = refuse(intent)
    override fun startActivities(intents: Array<out Intent>?) = refuse(intents?.firstOrNull())
    override fun startActivities(intents: Array<out Intent>?, options: Bundle?) = refuse(intents?.firstOrNull())
    private fun refuse(intent: Intent?) {
        Log.i("VyseCloudStream", "an extension wanted to open ${intent?.action}")
    }

    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = super.getSharedPreferences(PREFS + (name ?: "default"), mode)
    override fun deleteSharedPreferences(name: String): Boolean = super.deleteSharedPreferences(PREFS + name)
    override fun getDatabasePath(name: String): File = File(folder("databases"), File(name).name)
    override fun openOrCreateDatabase(name: String, mode: Int, factory: SQLiteDatabase.CursorFactory?): SQLiteDatabase =
        SQLiteDatabase.openOrCreateDatabase(getDatabasePath(name), factory)
    override fun openOrCreateDatabase(name: String, mode: Int, factory: SQLiteDatabase.CursorFactory?, onError: DatabaseErrorHandler?): SQLiteDatabase =
        SQLiteDatabase.openOrCreateDatabase(getDatabasePath(name).path, factory, onError)
    override fun deleteDatabase(name: String): Boolean = SQLiteDatabase.deleteDatabase(getDatabasePath(name))
    override fun databaseList(): Array<String> = folder("databases").list() ?: emptyArray()

    companion object {
        const val PREFS = "cloudstream_"
    }
}
