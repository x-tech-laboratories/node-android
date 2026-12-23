package nodeandroid.sharedtest;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.SharedLibraryInfo;
import android.content.pm.Signature;
import android.os.Build;
import android.os.Bundle;
import dalvik.system.BaseDexClassLoader;
import java.io.BufferedReader;
import java.io.FileReader;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * Finds the Node.js runtime package, checks that it is the one this app
 * trusts and needs, and loads its libnode.so into this process.
 */
public final class NodeRuntime {
  public static final String PACKAGE = "com.xtechlaboratories.noderuntime";
  public static final String STATIC_LIBRARY = "com.xtechlaboratories.noderuntime";
  public static final String META_NODE_VERSION = "nodeandroid.NODE_VERSION";
  public static final String META_NODE_MAJOR = "nodeandroid.NODE_MAJOR";
  public static final String META_NAPI_VERSION = "nodeandroid.NAPI_VERSION";

  /** The Node.js major this app's JNI glue and JavaScript are written for. */
  public static final int NODE_MAJOR = 24;
  /** The lowest N-API version this app's addons need. */
  public static final int MIN_NAPI_VERSION = 8;

  private static final String ABI = "arm64-v8a";
  /** Hidden Context flag: tell the system this process uses the package's code. */
  private static final int CONTEXT_REGISTER_PACKAGE = 0x40000000;

  public enum State { OK, NOT_INSTALLED, WRONG_SIGNER, TOO_OLD, INCOMPATIBLE }

  /** What the app found. Never throws; the app shows the state to the user. */
  public static final class Status {
    public final State state;
    public final String detail;
    public final long versionCode;
    public final String nodeVersion;
    public final ApplicationInfo app;

    Status(State state, String detail, long versionCode, String nodeVersion, ApplicationInfo app) {
      this.state = state;
      this.detail = detail;
      this.versionCode = versionCode;
      this.nodeVersion = nodeVersion;
      this.app = app;
    }

    @Override
    public String toString() {
      return state + " versionCode=" + versionCode + " node=" + nodeVersion + " (" + detail + ")";
    }
  }

  private NodeRuntime() {}

  /** Checks an ordinary runtime package: installed, signer, versionCode, Node major, N-API. */
  @SuppressWarnings("deprecation")
  public static Status check(Context ctx, String pkg, String certSha256Hex,
                             long minVersionCode, int nodeMajor, int minNapi) {
    PackageManager pm = ctx.getPackageManager();
    PackageInfo pi;
    try {
      int flags = PackageManager.GET_META_DATA
          | (Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES
                                         : PackageManager.GET_SIGNATURES);
      pi = pm.getPackageInfo(pkg, flags);
    } catch (PackageManager.NameNotFoundException e) {
      return new Status(State.NOT_INSTALLED, pkg + " not installed or not visible", -1, null, null);
    }
    long vc = Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode;
    Bundle md = pi.applicationInfo.metaData;
    String nodeVersion = md == null ? null : md.getString(META_NODE_VERSION);
    int major = md == null ? -1 : md.getInt(META_NODE_MAJOR, -1);
    int napi = md == null ? -1 : md.getInt(META_NAPI_VERSION, -1);

    // The signer first: nothing else in a package from someone else counts.
    String signers = signerDigests(pi);
    if (!signedBy(pm, pi, certSha256Hex)) {
      return new Status(State.WRONG_SIGNER, "signed by " + signers, vc, nodeVersion, null);
    }
    if (vc < minVersionCode) {
      return new Status(State.TOO_OLD, "need versionCode >= " + minVersionCode, vc, nodeVersion, null);
    }
    if (major != nodeMajor || napi < minNapi) {
      return new Status(State.INCOMPATIBLE, "node major " + major + " napi " + napi
          + ", need major " + nodeMajor + " napi >= " + minNapi, vc, nodeVersion, null);
    }
    return new Status(State.OK, "major " + major + " napi " + napi + " sourceDir "
        + pi.applicationInfo.sourceDir + " extractNativeLibs "
        + ((pi.applicationInfo.flags & ApplicationInfo.FLAG_EXTRACT_NATIVE_LIBS) != 0),
        vc, nodeVersion, pi.applicationInfo);
  }

  /** Checks a runtime declared as a static shared library; the system checked its signer. */
  @SuppressWarnings("deprecation")
  public static Status checkStaticLibrary(Context ctx, String name, long minVersion) {
    if (Build.VERSION.SDK_INT < 26) {
      return new Status(State.NOT_INSTALLED, "static shared libraries need Android 8.0", -1, null, null);
    }
    List<SharedLibraryInfo> libs = ctx.getPackageManager().getSharedLibraries(0);
    StringBuilder seen = new StringBuilder();
    for (SharedLibraryInfo lib : libs) {
      seen.append(lib.getName()).append(' ');
      if (!name.equals(lib.getName())) {
        continue;
      }
      long v = Build.VERSION.SDK_INT >= 28 ? lib.getLongVersion() : lib.getVersion();
      String from = lib.getDeclaringPackage() == null ? "?" : lib.getDeclaringPackage().toString();
      String detail = "static library version " + v + " type " + lib.getType() + " from " + from
          + "; sharedLibraryFiles " + join(ctx.getApplicationInfo().sharedLibraryFiles);
      return new Status(v < minVersion ? State.TOO_OLD : State.OK, detail, v, null, null);
    }
    // getSharedLibraries() does not list a static library to the app that
    // uses it; the system has already checked its version and signer at
    // install time, so finding its APK on this app's path is enough.
    String[] files = ctx.getApplicationInfo().sharedLibraryFiles;
    if (files != null) {
      for (String f : files) {
        if (f.contains(PACKAGE)) {
          return new Status(State.OK, "static library APK on this app's path: " + join(files),
              -1, null, null);
        }
      }
    }
    return new Status(State.NOT_INSTALLED, "not among visible shared libraries: " + seen
        + "; sharedLibraryFiles " + join(files), -1, null, null);
  }

  /**
   * Loads libc++_shared.so and libnode.so from the runtime the way named by
   * {@code way}, then this app's own JNI glue. Returns what was loaded.
   */
  public static String load(Context ctx, Status st, String way) throws Exception {
    String cxx;
    String node;
    switch (way) {
      case "extracted": {
        // Runtime installed with extractNativeLibs="true": real files.
        String dir = st.app.nativeLibraryDir;
        cxx = dir + "/libc++_shared.so";
        node = dir + "/libnode.so";
        break;
      }
      case "inapk": {
        // Runtime with stored, aligned libraries: the linker opens them inside the APK.
        String zip = st.app.sourceDir + "!/lib/" + ABI + "/";
        cxx = zip + "libc++_shared.so";
        node = zip + "libnode.so";
        break;
      }
      case "context":
      case "contextreg": {
        // The runtime's own class loader knows where its libraries are,
        // whichever way they are packaged.
        int flags = Context.CONTEXT_INCLUDE_CODE | Context.CONTEXT_IGNORE_SECURITY;
        if (way.equals("contextreg")) {
          flags |= CONTEXT_REGISTER_PACKAGE;
        }
        Context rc = ctx.createPackageContext(st.app.packageName, flags);
        ClassLoader cl = rc.getClassLoader();
        if (!(cl instanceof BaseDexClassLoader)) {
          throw new IllegalStateException("runtime class loader is " + cl);
        }
        cxx = ((BaseDexClassLoader) cl).findLibrary("c++_shared");
        node = ((BaseDexClassLoader) cl).findLibrary("node");
        if (cxx == null || node == null) {
          throw new IllegalStateException("runtime class loader found c++_shared=" + cxx
              + " node=" + node + " in " + cl);
        }
        break;
      }
      case "staticlib": {
        // The system put the library's APK on this app's search path.
        String found = ctx.getClassLoader() instanceof BaseDexClassLoader
            ? ((BaseDexClassLoader) ctx.getClassLoader()).findLibrary("node") : null;
        System.loadLibrary("c++_shared");
        System.loadLibrary("node");
        System.loadLibrary("smoke");
        return "loadLibrary(node) found " + found;
      }
      default:
        throw new IllegalArgumentException("unknown way " + way);
    }
    System.load(cxx);
    System.load(node);
    // DT_NEEDED libnode.so of the glue resolves to the library loaded above.
    System.loadLibrary("smoke");
    return node;
  }

  /** The distinct runtime files mapped in this process: libnode.so, or the runtime APK. */
  public static String libnodeMappings() {
    Set<String> paths = new LinkedHashSet<>();
    try (BufferedReader r = new BufferedReader(new FileReader("/proc/self/maps"))) {
      String line;
      while ((line = r.readLine()) != null) {
        int i = line.indexOf('/');
        if ((line.contains("libnode") || line.contains("noderuntime")) && i >= 0) {
          paths.add(line.substring(i));
        }
      }
    } catch (Exception e) {
      return "maps unreadable: " + e;
    }
    return paths.toString();
  }

  @SuppressWarnings("deprecation")
  private static boolean signedBy(PackageManager pm, PackageInfo pi, String hex) {
    byte[] want = unhex(hex);
    if (Build.VERSION.SDK_INT >= 28) {
      return pm.hasSigningCertificate(pi.packageName, want, PackageManager.CERT_INPUT_SHA256);
    }
    Signature[] sigs = pi.signatures;
    return sigs != null && sigs.length == 1 && MessageDigest.isEqual(want, sha256(sigs[0].toByteArray()));
  }

  @SuppressWarnings("deprecation")
  private static String signerDigests(PackageInfo pi) {
    Signature[] sigs;
    if (Build.VERSION.SDK_INT >= 28) {
      sigs = pi.signingInfo == null ? null : pi.signingInfo.getApkContentsSigners();
    } else {
      sigs = pi.signatures;
    }
    List<String> out = new ArrayList<>();
    if (sigs != null) {
      for (Signature s : sigs) {
        out.add(hex(sha256(s.toByteArray())));
      }
    }
    return out.toString();
  }

  private static byte[] sha256(byte[] data) {
    try {
      return MessageDigest.getInstance("SHA-256").digest(data);
    } catch (Exception e) {
      throw new IllegalStateException(e);
    }
  }

  private static byte[] unhex(String s) {
    s = s.replace(":", "");
    byte[] b = new byte[s.length() / 2];
    for (int i = 0; i < b.length; i++) {
      b[i] = (byte) Integer.parseInt(s.substring(2 * i, 2 * i + 2), 16);
    }
    return b;
  }

  private static String hex(byte[] b) {
    StringBuilder sb = new StringBuilder();
    for (byte x : b) {
      sb.append(String.format("%02x", x));
    }
    return sb.toString();
  }

  private static String join(String[] a) {
    return a == null ? "none" : String.join(",", a);
  }
}
