package nodeandroid.smoke;

/** Starts one Node.js instance in this process through libnode.so. */
public final class NodeRunner {
  static {
    System.loadLibrary("c++_shared");
    System.loadLibrary("node");
    System.loadLibrary("smoke");
  }

  private NodeRunner() {}

  /**
   * Runs node with the given arguments (args[0] is the program name) and
   * returns its exit code. Node can only be started once per process.
   */
  public static native int start(String[] args, String logPath, String tmpDir);
}
