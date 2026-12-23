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

/**
 * Node.js can start only once per process, so each test is run by its own
 * "am instrument -e class ...#method" call (see run-on-device.sh).
 */
@RunWith(AndroidJUnit4.class)
public class SmokeTest {
  private static final String TAG = "NodeAndroidSmoke";

  @Test
  public void nodeRunsSmokeScript() throws Exception {
    Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
    String expected = InstrumentationRegistry.getArguments().getString("nodeVersion");
    assertTrue("pass -e nodeVersion vX.Y.Z to the instrumentation", expected != null);

    File files = ctx.getFilesDir();
    File script = copyAsset(ctx, "smoke.js", files);
    copyAssetDir(ctx, "tls", files);
    String addon = ctx.getApplicationInfo().nativeLibraryDir + "/libsmokeaddon.so";
    String output = run(ctx, "smoke.log",
        "node", script.getAbsolutePath(), files.getAbsolutePath(), addon, expected);
    assertTrue("smoke marker missing; output:\n" + output, output.contains("SMOKE_OK"));
  }

  /** English-only ICU plus the full ICU data file loaded at start. */
  @Test
  public void nodeLoadsFullIcuData() throws Exception {
    Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
    File files = ctx.getFilesDir();
    File script = copyAsset(ctx, "icu.js", files);
    File icuDir = copyAssetDir(ctx, "icu", files);
    String output = run(ctx, "icu.log",
        "node", "--icu-data-dir=" + icuDir.getAbsolutePath(), script.getAbsolutePath(),
        files.getAbsolutePath());
    assertTrue("ICU marker missing; output:\n" + output, output.contains("ICU_OK"));
  }

  private static String run(Context ctx, String logName, String... args) throws Exception {
    File log = new File(ctx.getFilesDir(), logName);
    long start = System.nanoTime();
    int rc = NodeRunner.start(args, log.getAbsolutePath(), ctx.getCacheDir().getAbsolutePath());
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
    return output;
  }

  private static File copyAsset(Context ctx, String name, File dir) throws java.io.IOException {
    File file = new File(dir, name);
    try (InputStream in = ctx.getAssets().open(name);
         OutputStream out = new FileOutputStream(file)) {
      copy(in, out);
    }
    return file;
  }

  private static File copyAssetDir(Context ctx, String name, File dir) throws java.io.IOException {
    File target = new File(dir, name);
    target.mkdirs();
    String[] entries = ctx.getAssets().list(name);
    assertTrue("asset directory " + name + " is empty", entries != null && entries.length > 0);
    for (String entry : entries) {
      try (InputStream in = ctx.getAssets().open(name + "/" + entry);
           OutputStream out = new FileOutputStream(new File(target, entry))) {
        copy(in, out);
      }
    }
    return target;
  }

  private static void copy(InputStream in, OutputStream out) throws java.io.IOException {
    byte[] b = new byte[8192];
    int n;
    while ((n = in.read(b)) > 0) {
      out.write(b, 0, n);
    }
  }
}
