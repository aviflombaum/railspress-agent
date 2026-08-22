# frozen_string_literal: true

require "rake/testtask"

Rake::TestTask.new(:"test:fast") do |task|
  task.libs << "test"
  task.test_files = Rake::FileList["test/**/*_test.rb"].exclude("test/integration/**/*_test.rb")
  task.warning = true
end

Rake::TestTask.new(:"test:contract") do |task|
  task.libs << "test"
  task.pattern = "test/integration/**/*_test.rb"
  task.warning = true
end

Rake::TestTask.new(:"test:distribution") do |task|
  task.description = "Run public distribution, bootstrap, lifecycle, and CLI contracts"
  task.libs << "test"
  task.test_files = Rake::FileList[
    "test/{archive,bootstrap_installer,cli,lifecycle,metadata_paths,release_client,version_distribution}_test.rb"
  ]
  task.warning = true
end

Rake::TestTask.new(:"test:live") do |task|
  task.description = "Run the opt-in live engine flow (requires RAILSPRESS_LIVE_ENGINE=1)"
  task.libs << "test"
  task.pattern = "test/integration/live_engine_flow_test.rb"
  task.warning = true
end

desc "Run the deterministic agent-kit test suite"
task test: "test:fast"

desc "Run fast and optional engine contract tests"
task all: ["test:fast", "test:contract"]

namespace :test do
  desc "Run fast and optional engine contract tests"
  task all: ["test:fast", "test:contract"]
end

task default: :test
