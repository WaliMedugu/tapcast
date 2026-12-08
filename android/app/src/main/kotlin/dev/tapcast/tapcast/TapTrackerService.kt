package dev.tapcast.tapcast

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.graphics.Rect
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent

/**
 * Optional helper the user switches on in Accessibility settings. While a
 * recording runs, every tapped control's centre is logged so auto-zoom has
 * something to follow.
 * Nothing is stored or sent anywhere outside a recording's own sidecar file.
 */
class TapTrackerService : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || !TelemetryStore.active || TelemetryStore.paused) return
        val longPress = when (event.eventType) {
            AccessibilityEvent.TYPE_VIEW_CLICKED -> false
            AccessibilityEvent.TYPE_VIEW_LONG_CLICKED -> true
            else -> return
        }
        val node = event.source ?: return
        val bounds = Rect()
        node.getBoundsInScreen(bounds)
        if (bounds.isEmpty) return
        TelemetryStore.addTap(bounds.exactCenterX(), bounds.exactCenterY(), longPress)
    }

    override fun onInterrupt() = Unit

    companion object {
        fun isEnabled(context: Context): Boolean {
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
            ) ?: return false
            val me = ComponentName(context, TapTrackerService::class.java)
            return enabled.split(':').any {
                ComponentName.unflattenFromString(it) == me
            }
        }
    }
}
