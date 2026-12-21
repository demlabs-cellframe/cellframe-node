package com.cellframe.node.runtime;

import android.content.Context;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

/** Installs bundled defaults into app-private storage without touching existing edits. */
public final class NodeEnvironment {
    private static final String BOOTSTRAP_MARKER = ".node-bootstrap-v1";

    private NodeEnvironment() {}

    public static File baseDirectory(Context context) {
        return new File(context.getFilesDir(), "node");
    }

    public static void prepare(Context context) throws IOException {
        File base = baseDirectory(context);
        ensureDirectory(base);

        File marker = new File(base, BOOTSTRAP_MARKER);
        if (!marker.exists()) {
            copyAssetTree(context, "etc", new File(base, "etc"));
            copyAssetTree(context, "share", new File(base, "share"));
            if (!marker.createNewFile()) {
                throw new IOException("Can't create bootstrap marker " + marker);
            }
        }

        String[] runtimeDirectories = {
                "var/run", "var/log", "var/lib/wallet", "var/lib/ca",
                "var/lib/global_db", "var/lib/network", "var/lib/plugins", "tmp"
        };
        for (String directory : runtimeDirectories) {
            ensureDirectory(new File(base, directory));
        }

        int result = NodeRuntime.initConfigs(
                base.getAbsolutePath(),
                new File(base, "share/default.setup").getAbsolutePath());
        if (result != 0) {
            throw new IOException("Node configuration initialization failed: " + result);
        }
    }

    private static void ensureDirectory(File directory) throws IOException {
        if (directory.exists()) {
            if (!directory.isDirectory()) {
                throw new IOException("Not a directory: " + directory);
            }
            return;
        }
        if (!directory.mkdirs() && !directory.isDirectory()) {
            throw new IOException("Can't create directory " + directory);
        }
    }

    private static void copyAssetTree(Context context, String assetPath, File target)
            throws IOException {
        String[] children = context.getAssets().list(assetPath);
        if (children == null || children.length == 0) {
            try {
                copyAssetFile(context, assetPath, target);
            } catch (FileNotFoundException emptyDirectory) {
                ensureDirectory(target);
            }
            return;
        }
        ensureDirectory(target);
        for (String child : children) {
            copyAssetTree(context, assetPath + "/" + child, new File(target, child));
        }
    }

    private static void copyAssetFile(Context context, String assetPath, File target)
            throws IOException {
        File parent = target.getParentFile();
        if (parent != null) {
            ensureDirectory(parent);
        }
        try (InputStream input = context.getAssets().open(assetPath);
             OutputStream output = new FileOutputStream(target)) {
            byte[] buffer = new byte[16384];
            int read;
            while ((read = input.read(buffer)) != -1) {
                output.write(buffer, 0, read);
            }
        }
    }
}
