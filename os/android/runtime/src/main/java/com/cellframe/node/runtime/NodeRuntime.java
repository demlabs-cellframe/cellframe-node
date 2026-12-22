package com.cellframe.node.runtime;

/** Thin typed bridge to the embedded Cellframe node runtime. */
public final class NodeRuntime {
    static {
        System.loadLibrary("cellframe-node-runtime-jni");
    }

    private NodeRuntime() {}

    /**
     * Runs the node until a stop request is made. Blocking; call from a worker thread.
     * The runtime cannot be started twice in one process after it returns.
     */
    public static native int run(String systemDirectory);

    /**
     * Runs the node with an extra config layer applied after the files on disk.
     * The overlay file stays outside the node config directory.
     */
    public static native int runWithOverlay(String systemDirectory, String overlayPath);

    /**
     * Runs the node with a main config overlay and per-network overlays named
     * &lt;network&gt;.cfg inside networkOverlayDirectory. Both paths stay outside the
     * node config directory. Empty paths disable the corresponding overlay.
     */
    public static native int runWithOverlays(
            String systemDirectory, String overlayPath, String networkOverlayDirectory);

    /** Wakes the node event loop and requests a snapshot-saving shutdown. */
    public static native void requestStop();

    /** True once initialization is complete and the node event loop is serving. */
    public static native boolean isReady();

    /** Machine-readable network state snapshot, or null while the node is not ready. */
    public static native String networksJson();

    /** Executes one node CLI command in-process and returns its raw response. */
    public static native String executeCli(String command);

    /** JSON array with the registered command names and help text. */
    public static native String commandCatalogJson();

    /** Applies the bundled node setup file to the given private base directory. */
    public static native int initConfigs(String baseDirectory, String setupFile);
}
