package nodeandroid.smoke;

/**
 * Starts one Node.js instance in this process through libnode.so. Same JNI
 * glue as the smoke app (test/android-smoke/native/smoke_jni.cpp), but this
 * class loads nothing itself: NodeRuntime loads libnode.so from the runtime
 * package first, then this app's glue.
 */
public final class NodeRunner {
  private NodeRunner() {}

  public static native int start(String[] args, String logPath, String tmpDir);
}
