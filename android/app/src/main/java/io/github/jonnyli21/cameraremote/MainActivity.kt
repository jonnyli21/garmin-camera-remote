package io.github.jonnyli21.cameraremote

import android.content.pm.ApplicationInfo
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    private lateinit var link: CompanionLink

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val tethered = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 &&
            intent.getBooleanExtra("connectiq_tethered", false)
        link = CompanionLink(this, tethered)
        link.start()
        setContent {
            MaterialTheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    Column(
                        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
                    ) {
                        Text(
                            text = stringResource(R.string.app_name),
                            style = MaterialTheme.typography.headlineMedium,
                        )
                        Text(link.transportStatus)
                        Text(if (link.available) "Link available" else "Link unavailable")
                        Button(onClick = link::ping, enabled = link.canPing) {
                            Text("Ping watch")
                        }
                        if (link.result.isNotEmpty()) Text(link.result)
                        for (trial in PreviewTrial.entries) {
                            Button(onClick = { link.sendPreview(trial) }, enabled = link.canSendPreview) {
                                Text(trial.label)
                            }
                        }
                        if (link.preview.result.isNotEmpty()) Text(link.preview.result)
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        link.resume()
    }

    override fun onPause() {
        link.pause()
        super.onPause()
    }

    override fun onDestroy() {
        link.close()
        super.onDestroy()
    }
}
