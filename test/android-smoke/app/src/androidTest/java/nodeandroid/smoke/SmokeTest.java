package nodeandroid.smoke;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.util.Log;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import org.junit.Test;
import org.junit.runner.RunWith;

@RunWith(AndroidJUnit4.class)
public class SmokeTest {
  private static final String TAG = "NodeAndroidSmoke";

  @Test
  public void nodeRunsSmokeScript() throws Exception {
    Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
    String expected = InstrumentationRegistry.getArguments().getString("nodeVersion");
    assertTrue("pass -e nodeVersion vX.Y.Z to the instrumentation", expected != null);

    File files = ctx.getFilesDir();
    File script = new File(files, "smoke.js");
    try (InputStream in = ctx.getAssets().open("smoke.js");
         OutputStream out = new FileOutputStream(script)) {
      copy(in, out);
    }
    File log = new File(files, "smoke.log");
    String addon = ctx.getApplicationInfo().nativeLibraryDir + "/libsmokeaddon.so";

    long start = System.nanoTime();
    int rc = NodeRunner.start(
        new String[] {"node", script.getAbsolutePath(), files.getAbsolutePath(), addon, expected},
        log.getAbsolutePath(), ctx.getCacheDir().getAbsolutePath());
    long ms = (System.nanoTime() - start) / 1_000_000;

    java.io.ByteArrayOutputStream buf = new java.io.ByteArrayOutputStream();
    try (InputStream in = new java.io.FileInputStream(log)) {
      copy(in, buf);
    }
    String output = new String(buf.toByteArray(), StandardCharsets.UTF_8);
    for (String line : output.split("\n")) {
      Log.i(TAG, line);
    }
    Log.i(TAG, "exit code " + rc + " after " + ms + " ms");
    assertEquals("node exit code; output:\n" + output, 0, rc);
    assertTrue("smoke marker missing; output:\n" + output, output.contains("SMOKE_OK"));
  }

  private static void copy(InputStream in, OutputStream out) throws java.io.IOException {
    byte[] b = new byte[8192];
    int n;
    while ((n = in.read(b)) > 0) {
      out.write(b, 0, n);
    }
  }
}
