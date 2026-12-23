package nodeandroid.sharedtest;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import android.content.Context;
import android.content.Intent;
import android.content.pm.LauncherActivityInfo;
import android.content.pm.LauncherApps;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Process;
import android.util.Log;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import nodeandroid.smoke.NodeRunner;
import org.junit.Test;
import org.junit.runner.RunWith;

/**
 * Run one method at a time from the host script (run-tests.sh), with
 * instrumentation arguments:
 *   way         extracted | inapk | context | contextreg | staticlib
 *   runtimePkg  runtime package id (default com.xtechlaboratories.noderuntime)
 *   expect      for state(): the state the app must report
 *   nodeVersion the expected process.version
 *   holdSeconds for serve(): how long Node keeps running at most
 * Each method logs one "RESULT ..." line under the tag SharedRuntime.
 */
@RunWith(AndroidJUnit4.class)
public class SharedRuntimeTest {
  private static final String TAG = "SharedRuntime";

  private final Bundle args = InstrumentationRegistry.getArguments();
  private final Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();

  private String arg(String key, String def) {
    String v = args.getString(key);
    return v == null ? def : v;
  }

  private static void result(String text) {
    Log.i(TAG, "RESULT " + text.replace('\n', ' '));
  }

  private NodeRuntime.Status checkRuntime() {
    if (arg("way", "extracted").equals("staticlib")) {
      return NodeRuntime.checkStaticLibrary(ctx, NodeRuntime.STATIC_LIBRARY,
          BuildConfig.MIN_RUNTIME_VERSION_CODE);
    }
    return NodeRuntime.check(ctx, arg("runtimePkg", NodeRuntime.PACKAGE),
        BuildConfig.RUNTIME_CERT_SHA256, BuildConfig.MIN_RUNTIME_VERSION_CODE,
        NodeRuntime.NODE_MAJOR, NodeRuntime.MIN_NAPI_VERSION);
  }

  /** What the app reports about the runtime, without loading anything. */
  @Test
  public void state() {
    String expect = arg("expect", "OK");
    NodeRuntime.Status s = checkRuntime();
    result("state " + s);
    assertEquals(s.toString(), expect, s.state.name());
  }

  /** Load libnode.so from the runtime package and run the smoke script. */
  @Test
  public void smoke() throws Exception {
    String way = arg("way", "extracted");
    NodeRuntime.Status s = loadRuntime(way);
    File files = ctx.getFilesDir();
    File script = copyAsset("smoke.js", files);
    // The TLS check's certificate (made by make-test-assets.sh --tls-only).
    File tls = new File(files, "tls");
    tls.mkdirs();
    copyAsset("tls/key.pem", tls, "key.pem");
    copyAsset("tls/cert.pem", tls, "cert.pem");
    File log = new File(files, "smoke.log");
    String addon = ctx.getApplicationInfo().nativeLibraryDir + "/libsmokeaddon.so";
    long start = System.nanoTime();
    int rc = NodeRunner.start(
        new String[] {"node", script.getAbsolutePath(), files.getAbsolutePath(), addon,
                      arg("nodeVersion", "")},
        log.getAbsolutePath(), ctx.getCacheDir().getAbsolutePath());
    long ms = (System.nanoTime() - start) / 1_000_000;
    String output = read(log);
    for (String line : output.split("\n")) {
      Log.i(TAG, line);
    }
    boolean ok = rc == 0 && output.contains("SMOKE_OK");
    result("smoke way=" + way + " " + (ok ? "PASS" : "FAIL") + " rc=" + rc + " ms=" + ms
        + " runtimeVersionCode=" + s.versionCode + " mapped=" + NodeRuntime.libnodeMappings());
    assertEquals("node exit code; output:\n" + output, 0, rc);
    assertTrue("smoke marker missing; output:\n" + output, output.contains("SMOKE_OK"));
  }

  /** Load the runtime and keep Node running (serve.js) until told to stop. */
  @Test
  public void serve() throws Exception {
    String way = arg("way", "extracted");
    loadRuntime(way);
    File files = ctx.getFilesDir();
    File script = copyAsset("serve.js", files);
    File log = new File(files, "serve.log");
    result("serve way=" + way + " started pid=" + Process.myPid()
        + " mapped=" + NodeRuntime.libnodeMappings());
    int rc = NodeRunner.start(
        new String[] {"node", script.getAbsolutePath(), files.getAbsolutePath(),
                      arg("holdSeconds", "120")},
        log.getAbsolutePath(), ctx.getCacheDir().getAbsolutePath());
    result("serve way=" + way + " ended rc=" + rc + " mapped=" + NodeRuntime.libnodeMappings()
        + " output=" + read(log).trim());
    assertEquals(0, rc);
  }

  /** Whether a launcher would show an icon for a package. */
  @Test
  public void launcher() throws Exception {
    String pkg = arg("runtimePkg", NodeRuntime.PACKAGE);
    PackageManager pm = ctx.getPackageManager();
    PackageInfo pi = pm.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES
        | PackageManager.GET_SERVICES | PackageManager.GET_RECEIVERS
        | PackageManager.GET_PROVIDERS | PackageManager.GET_PERMISSIONS);
    int components = len(pi.activities) + len(pi.services) + len(pi.receivers) + len(pi.providers);
    int permissions = pi.requestedPermissions == null ? 0 : pi.requestedPermissions.length;
    Intent main = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(pkg);
    int launcherActivities = pm.queryIntentActivities(main, 0).size();
    String shown;
    try {
      LauncherApps la = (LauncherApps) ctx.getSystemService(Context.LAUNCHER_APPS_SERVICE);
      List<LauncherActivityInfo> list = la.getActivityList(pkg, Process.myUserHandle());
      StringBuilder sb = new StringBuilder().append(list.size());
      for (LauncherActivityInfo i : list) {
        sb.append(' ').append(i.getComponentName().flattenToShortString());
      }
      shown = sb.toString();
    } catch (Exception e) {
      shown = "error " + e;
    }
    result("launcher pkg=" + pkg + " components=" + components + " permissions=" + permissions
        + " launcherActivities=" + launcherActivities + " launcherAppsEntries=" + shown);
  }

  private NodeRuntime.Status loadRuntime(String way) {
    NodeRuntime.Status s = checkRuntime();
    if (s.state != NodeRuntime.State.OK) {
      result("load way=" + way + " refused: " + s);
      fail("runtime not usable: " + s);
    }
    try {
      String loaded = NodeRuntime.load(ctx, s, way);
      result("load way=" + way + " ok: " + loaded + " runtime " + s);
    } catch (Throwable t) {
      result("load way=" + way + " FAILED: " + t + " runtime " + s);
      fail("load failed: " + t);
    }
    return s;
  }

  private File copyAsset(String name, File dir) throws java.io.IOException {
    return copyAsset(name, dir, name);
  }

  private File copyAsset(String name, File dir, String target) throws java.io.IOException {
    File f = new File(dir, target);
    try (InputStream in = ctx.getAssets().open(name);
         OutputStream out = new FileOutputStream(f)) {
      copy(in, out);
    }
    return f;
  }

  private static String read(File f) throws java.io.IOException {
    ByteArrayOutputStream buf = new ByteArrayOutputStream();
    try (InputStream in = new FileInputStream(f)) {
      copy(in, buf);
    }
    return new String(buf.toByteArray(), StandardCharsets.UTF_8);
  }

  private static void copy(InputStream in, OutputStream out) throws java.io.IOException {
    byte[] b = new byte[8192];
    int n;
    while ((n = in.read(b)) > 0) {
      out.write(b, 0, n);
    }
  }

  private static int len(Object[] a) {
    return a == null ? 0 : a.length;
  }
}
