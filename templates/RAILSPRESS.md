---
railspress:
  host: https://blog.example.test
  api_base: https://blog.example.test/railspress/api/v1
  token_file: $HOME/.railspress/tokens/blog.example.test
---

# RailsPress

This project publishes through the RailsPress API. Replace the placeholder
values above with the host, API base, and exact token path from RailsPress
admin-generated instructions.

The API token is stored outside this repository at `token_file`. Never add an
API token, bootstrap token, or authorization header to this file.
