//
// Created by dpuzyrkov on 9/17/24.
//


#ifndef NODE_CELLFRAME_NODE_H
#define NODE_CELLFRAME_NODE_H
extern "C"
{

int main( int argc, const char **argv );
void set_global_sys_dir(const char *dir);
/* Embedded mode skips process signal handlers and plugins. A stop request
 * saves snapshots and returns from the runtime; the host owns the process and
 * must terminate it before starting another instance. */
int cellframe_node_run_embedded(const char *system_dir);
int cellframe_node_run_embedded_with_overlay(const char *system_dir, const char *overlay_path);
int cellframe_node_run_embedded_with_overlays(const char *system_dir, const char *overlay_path,
                                              const char *network_overlay_dir);
int cellframe_node_request_stop(void);
int cellframe_node_is_ready(void);
char *cellframe_node_networks_json(void);
char *cellframe_node_cli_commands_json(void);
void cellframe_node_free_string(char *a_string);
typedef bool (*dap_notify_data_user_callback_t)(const char *data);
void dap_notify_data_set_user_callback(dap_notify_data_user_callback_t callback);
char *dap_cli_exec(int argc, char **argv, int a_version);
const char *dap_node_version();

};
#endif //NODE_CELLFRAME_NODE_H
