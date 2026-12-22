#include <jni.h>

#include <cctype>
#include <exception>
#include <optional>
#include <string>
#include <vector>

#include "../cellframe-node.h"
#include "../../conftool/cellframe-node-config.h"

namespace {

std::string to_string(JNIEnv* env, jstring value)
{
    if (!value)
        return {};
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (!chars)
        return {};
    std::string result(chars);
    env->ReleaseStringUTFChars(value, chars);
    return result;
}

std::optional<std::vector<std::string>> split_command(const std::string& line)
{
    std::vector<std::string> tokens;
    std::string current;
    bool in_single = false;
    bool in_double = false;
    bool has_token = false;
    for (char raw : line) {
        const auto ch = static_cast<unsigned char>(raw);
        if (in_single) {
            if (raw == '\'') {
                in_single = false;
            } else {
                current.push_back(raw);
            }
        } else if (in_double) {
            if (raw == '"') {
                in_double = false;
            } else {
                current.push_back(raw);
            }
        } else if (raw == '\'') {
            in_single = true;
            has_token = true;
        } else if (raw == '"') {
            in_double = true;
            has_token = true;
        } else if (std::isspace(ch)) {
            if (has_token || !current.empty()) {
                tokens.push_back(current);
                current.clear();
                has_token = false;
            }
        } else {
            current.push_back(raw);
            has_token = true;
        }
    }
    if (in_single || in_double) {
        return std::nullopt;
    }
    if (has_token || !current.empty()) {
        tokens.push_back(current);
    }
    return tokens;
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_run(JNIEnv* env, jclass, jstring system_dir)
{
    const std::string path = to_string(env, system_dir);
    if (path.empty())
        return -1;
    return cellframe_node_run_embedded(path.c_str());
}

extern "C" JNIEXPORT jint JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_runWithOverlay(
    JNIEnv* env, jclass, jstring system_dir, jstring overlay_path)
{
    const std::string path = to_string(env, system_dir);
    if (path.empty())
        return -1;
    const std::string overlay = to_string(env, overlay_path);
    return cellframe_node_run_embedded_with_overlay(
        path.c_str(), overlay.empty() ? nullptr : overlay.c_str());
}

extern "C" JNIEXPORT jint JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_runWithOverlays(
    JNIEnv* env, jclass, jstring system_dir, jstring overlay_path, jstring network_overlay_dir)
{
    const std::string path = to_string(env, system_dir);
    if (path.empty())
        return -1;
    const std::string overlay = to_string(env, overlay_path);
    const std::string network_overlay = to_string(env, network_overlay_dir);
    return cellframe_node_run_embedded_with_overlays(
        path.c_str(),
        overlay.empty() ? nullptr : overlay.c_str(),
        network_overlay.empty() ? nullptr : network_overlay.c_str());
}

extern "C" JNIEXPORT void JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_requestStop(JNIEnv*, jclass)
{
    cellframe_node_request_stop();
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_isReady(JNIEnv*, jclass)
{
    return cellframe_node_is_ready() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_networksJson(JNIEnv* env, jclass)
{
    char *json = cellframe_node_networks_json();
    if (!json)
        return nullptr;
    jstring result = env->NewStringUTF(json);
    cellframe_node_free_string(json);
    return result;
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_executeCli(JNIEnv* env, jclass, jstring command)
{
    auto tokens = split_command(to_string(env, command));
    if (!tokens) {
        return env->NewStringUTF("Unterminated quote.");
    }
    if (tokens->empty()) {
        return env->NewStringUTF("Empty command.");
    }
    std::vector<char*> argv;
    argv.reserve(tokens->size() + 1);
    for (auto& token : *tokens) {
        argv.push_back(token.data());
    }
    argv.push_back(nullptr);
    char *response = dap_cli_exec(static_cast<int>(argv.size()), argv.data(), 1);
    if (!response) {
        return env->NewStringUTF("No response.");
    }
    jstring result = env->NewStringUTF(response);
    cellframe_node_free_string(response);
    return result;
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_commandCatalogJson(JNIEnv* env, jclass)
{
    char *json = cellframe_node_cli_commands_json();
    if (!json) {
        return env->NewStringUTF("[]");
    }
    jstring result = env->NewStringUTF(json);
    cellframe_node_free_string(json);
    return result;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_cellframe_node_runtime_NodeRuntime_initConfigs(
    JNIEnv* env, jclass, jstring base_path, jstring setup_file_path)
{
    try {
        conftool::populate_variables(to_string(env, base_path));
        return conftool::init_configs(to_string(env, setup_file_path), 0, true);
    } catch (const std::exception&) {
        return -1;
    }
}
