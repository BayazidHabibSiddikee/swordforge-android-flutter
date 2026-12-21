package com.sword.swordforge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class VideoActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != null) {
            MainActivity.videoActionChannel?.invokeMethod("onVideoAction", action)
            
            if (action == VideoForegroundService.ACTION_STOP) {
                // stopService works from a background context; startService
                // here throws (and leaves the notification stuck).
                val stopIntent = Intent(context, VideoForegroundService::class.java)
                context.stopService(stopIntent)
            }
        }
    }
}
