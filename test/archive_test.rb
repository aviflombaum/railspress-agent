# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "fileutils"
require "zlib"

class ArchiveTest < Minitest::Test
  Archive = RailspressAgent::Archive
  Distribution = RailspressAgent::Distribution

  def test_build_is_deterministic_and_contains_only_the_release_allowlist
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      source.join("docs").mkpath
      source.join("docs/.DS_Store").binwrite("Finder metadata")
      first = Pathname(temporary).join("first")
      second = Pathname(temporary).join("second")

      result_one = Archive.build(source_root: source, output_directory: first, version: "0.1.0", commit: "a" * 40)
      source.glob("**/*").each { |path| File.utime(1_700_000_000, 1_700_000_000, path) unless path.symlink? }
      result_two = Archive.build(source_root: source, output_directory: second, version: "0.1.0", commit: "a" * 40)

      assert_equal result_one.fetch(:sha256), result_two.fetch(:sha256)
      assert_equal File.binread(result_one.fetch(:archive)), File.binread(result_two.fetch(:archive))
      assert_equal "#{result_one.fetch(:sha256)}  #{Distribution::ARCHIVE_NAME}\n", first.join(Distribution::CHECKSUMS_NAME).read

      manifest = JSON.parse(first.join(Distribution::RELEASE_MANIFEST_NAME).read)
      paths = manifest.fetch("files").map { |file| file.fetch("path") }
      assert_includes paths, "bin/railspress-agent"
      assert_includes paths, "lib/example.rb"
      assert_includes paths, "scripts/store-token"
      refute_includes paths, "scripts/build-release"
      refute_includes paths, "scripts/check-public-installer"
      refute_includes paths, "scripts/stage-domain-installer"
      refute_includes paths, "test/not-packaged.txt"
      refute_includes paths, "private.key"
      refute_includes paths, "docs/.DS_Store"
      assert_equal "a" * 40, manifest.fetch("commit")
      assert_equal Distribution::MINIMUM_RUBY, manifest.fetch("minimum_ruby")
    end
  end

  def test_real_source_package_inventory_includes_api_runtime
    files = Archive.package_files(ROOT.to_s).map(&:first)
    %w[
      lib/railspress_agent/http_client.rb
      lib/railspress_agent/output_sanitizer.rb
      lib/railspress_agent/credential_reader.rb
      lib/railspress_agent/project_config.rb
      lib/railspress_agent/token_input.rb
      lib/railspress_agent/prime_response.rb
      lib/railspress_agent/prime_client.rb
      lib/railspress_agent/token_store.rb
      lib/railspress_agent/bootstrap_response.rb
      lib/railspress_agent/onboarding.rb
    ].each { |path| assert_includes files, path }
  end

  def test_built_archive_round_trips_and_preserves_normalized_modes
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      result = Archive.build(source_root: source, output_directory: Pathname(temporary).join("dist"), version: "0.1.0", commit: "b" * 40)
      destination = Pathname(temporary).join("extract")

      root = Pathname(Archive.validate_and_extract(result.fetch(:archive), destination:, expected_version: "0.1.0", expected_sha256: result.fetch(:sha256)))

      assert_equal "0.1.0\n", root.join("VERSION").read
      assert_equal 0o755, root.join("bin/railspress-agent").stat.mode & 0o777
      assert_equal 0o644, root.join("lib/example.rb").stat.mode & 0o777
      assert_equal Distribution.archive_root("0.1.0"), root.basename.to_s
    end
  end

  def test_validate_extracted_rejects_every_unexpected_descendant
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      result = Archive.build(source_root: source, output_directory: Pathname(temporary).join("dist"), version: "0.1.0", commit: "b" * 40)
      root = Pathname(Archive.validate_and_extract(result.fetch(:archive), destination: Pathname(temporary).join("extract"), expected_version: "0.1.0"))

      File.symlink(root.join("missing-target"), root.join("broken-link"))
      assert_error("invalid_release") { Archive.validate_extracted(root, expected_version: "0.1.0") }
      root.join("broken-link").unlink

      root.join("unexpected-empty-directory").mkpath
      assert_error("invalid_release") { Archive.validate_extracted(root, expected_version: "0.1.0") }
      root.join("unexpected-empty-directory").rmdir

      assert Archive.validate_extracted(root, expected_version: "0.1.0")
    end
  end

  def test_build_rejects_invalid_commit_symlink_and_oversized_source
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      assert_error("invalid_release") do
        Archive.build(source_root: source, output_directory: Pathname(temporary).join("bad-commit"), version: "0.1.0", commit: "abc")
      end

      File.symlink(source.join("VERSION"), source.join("bin/link"))
      assert_error("unsafe_package") do
        Archive.build(source_root: source, output_directory: Pathname(temporary).join("symlink"), version: "0.1.0", commit: "c" * 40)
      end
      source.join("bin/link").unlink

      source.join("lib/large.rb").write("")
      File.truncate(source.join("lib/large.rb"), Archive::MAX_FILE_BYTES + 1)
      assert_error("unsafe_package") do
        Archive.build(source_root: source, output_directory: Pathname(temporary).join("large"), version: "0.1.0", commit: "c" * 40)
      end
      source.join("lib/large.rb").unlink

      source.join("docs").mkpath
      source.join("docs/secret.md").write(api_token("release"))
      assert_error("unsafe_package") do
        Archive.build(source_root: source, output_directory: Pathname(temporary).join("secret"), version: "0.1.0", commit: "c" * 40)
      end
    end
  end

  def test_build_never_replaces_an_existing_release_asset
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      output = Pathname(temporary).join("dist")
      output.mkpath
      archive = output.join(Distribution::ARCHIVE_NAME)
      archive.write("foreign sentinel")

      assert_error("release_asset_conflict") do
        Archive.build(source_root: source, output_directory: output, version: "0.1.0", commit: "a" * 40)
      end
      assert_equal "foreign sentinel", archive.read
      refute output.join(Distribution::CHECKSUMS_NAME).exist?
      refute output.join(Distribution::RELEASE_MANIFEST_NAME).exist?
    end
  end

  def test_failed_asset_set_publication_removes_its_partial_archive
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      output = Pathname(temporary).join("dist")

      Archive.stub(:atomic_write, ->(*) { raise IOError, "injected publication failure" }) do
        assert_raises(IOError) do
          Archive.build(source_root: source, output_directory: output, version: "0.1.0", commit: "a" * 40)
        end
      end
      assert_empty output.children
    end
  end

  def test_stable_release_mode_rejects_a_prerelease_before_git_checks
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      source.join("VERSION").write("0.1.0-rc.1\n")
      assert_error("prerelease_not_publishable") do
        Archive.build(
          source_root: source,
          output_directory: Pathname(temporary).join("dist"),
          version: "0.1.0-rc.1",
          commit: "a" * 40,
          release: true
        )
      end
    end
  end

  def test_build_rejects_runtime_version_that_disagrees_with_version_file
    Dir.mktmpdir("railspress-archive-") do |temporary|
      source = create_source_tree(Pathname(temporary).join("source"))
      source.join("lib/railspress_agent").mkpath
      source.join("lib/railspress_agent/version.rb").write(<<~RUBY)
        module RailspressAgent
          VERSION = "0.1.1"
        end
      RUBY

      assert_error("version_mismatch") do
        Archive.build(source_root: source, output_directory: Pathname(temporary).join("dist"), version: "0.1.0", commit: "c" * 40)
      end

      source.join("lib/railspress_agent/version.rb").write(<<~RUBY)
        module RailspressAgent
          VERSION = "0.1.0"
        end
      RUBY
      assert Archive.build(source_root: source, output_directory: Pathname(temporary).join("matching"), version: "0.1.0", commit: "c" * 40)
    end
  end

  def test_extract_rejects_wrong_digest_unsafe_paths_types_and_collisions
    Dir.mktmpdir("railspress-archive-") do |temporary|
      archive = Pathname(temporary).join("unsafe.tar.gz")
      destination = Pathname(temporary).join("extract")

      write_archive(archive, [["#{Distribution.archive_root("0.1.0")}/../escape", "x", "0"]])
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination:, expected_version: "0.1.0") }

      write_archive(archive, [["#{Distribution.archive_root("0.1.0")}/link", "target", "2"]])
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("type"), expected_version: "0.1.0") }

      write_archive(archive, [["#{Distribution.archive_root("0.1.0")}/setuid", "x", "0", 0o4755]])
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("mode"), expected_version: "0.1.0") }

      root = Distribution.archive_root("0.1.0")
      write_archive(archive, [["#{root}/README", "one", "0"], ["#{root}/readme", "two", "0"]])
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("collision"), expected_version: "0.1.0") }

      assert_error("checksum_mismatch") do
        Archive.validate_and_extract(archive, destination: Pathname(temporary).join("digest"), expected_version: "0.1.0", expected_sha256: "0" * 64)
      end
    end
  end

  def test_extract_rejects_corrupt_header_and_noncanonical_terminator
    Dir.mktmpdir("railspress-archive-") do |temporary|
      archive = Pathname(temporary).join("bad.tar.gz")
      root = Distribution.archive_root("0.1.0")

      write_archive(archive, [["#{root}/VERSION", "0.1.0\n", "0"]], corrupt_header: true)
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("header"), expected_version: "0.1.0") }

      write_archive(archive, [["#{root}/VERSION", "0.1.0\n", "0"]], terminator_blocks: 1)
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("terminator"), expected_version: "0.1.0") }

      write_archive(archive, [["#{root}/VERSION", "0.1.0\n", "0"]], trailing: "untrusted")
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("trailing"), expected_version: "0.1.0") }

      write_archive(archive, [["#{root}/VERSION", "0.1.0\n", "0"]])
      File.open(archive, "ab") { |file| file.write("appended") }
      assert_error("invalid_archive") { Archive.validate_and_extract(archive, destination: Pathname(temporary).join("appended"), expected_version: "0.1.0") }

      write_archive(archive, [["#{root}/VERSION", "0.1.0\n", "0"]], trailing: "x" * (8 * 1024 * 1024))
      assert_error("invalid_archive") do
        Archive.validate_and_extract(archive, destination: Pathname(temporary).join("compressed-tail"), expected_version: "0.1.0")
      end
    end
  end

  def test_manifest_contract_rejects_duplicates_reserved_paths_secrets_and_metadata_drift
    manifest = valid_manifest
    assert_same manifest, Archive.validate_manifest!(manifest, expected_version: "0.1.0")

    duplicate = Marshal.load(Marshal.dump(manifest))
    duplicate["files"] << duplicate.fetch("files").first.merge("path" => "version")
    assert_error("invalid_release") { Archive.validate_manifest!(duplicate, expected_version: "0.1.0") }

    reserved = Marshal.load(Marshal.dump(manifest))
    reserved["files"].first["path"] = Distribution::RELEASE_MANIFEST_NAME
    assert_error("invalid_release") { Archive.validate_manifest!(reserved, expected_version: "0.1.0") }

    secret = Marshal.load(Marshal.dump(manifest))
    secret["note"] = api_token("manifest")
    assert_error("invalid_release") { Archive.validate_manifest!(secret, expected_version: "0.1.0") }

    drifted = Marshal.load(Marshal.dump(manifest))
    drifted["minimum_ruby"] = "2.7.0"
    assert_error("invalid_release") { Archive.validate_manifest!(drifted, expected_version: "0.1.0") }

    invalid_digest = Marshal.load(Marshal.dump(manifest))
    invalid_digest["files"].first["sha256"] = 123
    assert_error("invalid_release") { Archive.validate_manifest!(invalid_digest, expected_version: "0.1.0") }
  end

  private

  def create_source_tree(root)
    root.join("bin").mkpath
    root.join("lib").mkpath
    root.join("test").mkpath
    root.join("scripts").mkpath
    root.join("VERSION").write("0.1.0\n")
    root.join("LICENSE").write("Test license\n")
    root.join("bin/railspress-agent").write("#!/bin/sh\nexit 0\n")
    root.join("bin/railspress-agent").chmod(0o755)
    root.join("lib/example.rb").write("EXAMPLE = true\n")
    root.join("lib/example.rb").chmod(0o600)
    root.join("test/not-packaged.txt").write("not packaged\n")
    root.join("private.key").write("not packaged\n")
    root.join("scripts/store-token").write("#!/bin/sh\n")
    root.join("scripts/build-release").write("#!/bin/sh\n")
    root.join("scripts/check-public-installer").write("#!/bin/sh\n")
    root.join("scripts/stage-domain-installer").write("#!/bin/sh\n")
    root
  end

  def valid_manifest
    {
      "schema" => Distribution::SCHEMA_VERSION,
      "product" => Distribution::PRODUCT,
      "version" => "0.1.0",
      "tag" => "v0.1.0",
      "commit" => "d" * 40,
      "minimum_ruby" => Distribution::MINIMUM_RUBY,
      "systems" => Distribution::SUPPORTED_SYSTEMS,
      "repository" => Distribution::REPOSITORY,
      "entrypoint" => "bin/railspress-agent",
      "files" => [{ "path" => "VERSION", "mode" => 0o644, "size" => 6, "sha256" => Digest::SHA256.hexdigest("0.1.0\n") }]
    }
  end

  def write_archive(path, entries, corrupt_header: false, terminator_blocks: 2, trailing: "")
    Zlib::GzipWriter.open(path.to_s) do |gzip|
      gzip.mtime = 0
      entries.each do |name, content, type, mode|
        header = Archive.tar_header(name, mode || 0o644, content.bytesize)
        if type != "0"
          header[156, 1] = type
          recalculate_checksum(header)
        end
        header.setbyte(0, header.getbyte(0) ^ 1) if corrupt_header
        gzip.write(header)
        gzip.write(content)
        gzip.write("\0" * ((Archive::BLOCK_SIZE - (content.bytesize % Archive::BLOCK_SIZE)) % Archive::BLOCK_SIZE))
      end
      gzip.write("\0" * Archive::BLOCK_SIZE * terminator_blocks)
      gzip.write(trailing)
    end
  end

  def recalculate_checksum(header)
    header[148, 8] = " " * 8
    header[148, 8] = format("%06o\0 ", header.bytes.sum)
  end

  def assert_error(code)
    error = assert_raises(RailspressAgent::Error) { yield }
    assert_equal code, error.code
  end
end
