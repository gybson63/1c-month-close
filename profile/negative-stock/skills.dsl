skill "workspace" {
  policy: "Read in/playbook.md and the A2A task text. Write notes under out/ only."
  allowed_tools: ["home.list", "home.read", "home.write"]
}

skill "answer42" {
  policy: "Use only when the task text contains allow-ui: true. One thin client on UT_Zakr. Do not open the month-close form while a job is running."
  allowed_tools: [
    "answer42.start_session",
    "answer42.stop_session",
    "answer42.open_navigation_link",
    "answer42.wait_client_idle",
    "answer42.field_value_text",
    "answer42.focus_object",
    "answer42.table_tree_rows",
    "answer42.table_choose_cell",
    "answer42.group_current_page",
    "answer42.table_set_field"
  ]
}
