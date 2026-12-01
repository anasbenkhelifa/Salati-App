package com.example.adhan_app

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Launcher shortcuts land here. Static shortcuts are started with
 * NEW_TASK | CLEAR_TASK, which would destroy a running MainActivity (and its
 * Flutter engine); forwarding with SINGLE_TOP | CLEAR_TOP instead brings the
 * existing app forward and delivers the page through onNewIntent.
 */
class ShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val page = intent?.getStringExtra(MainActivity.EXTRA_PAGE)
        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            )
            if (page != null) putExtra(MainActivity.EXTRA_PAGE, page)
        })
        finish()
    }
}
