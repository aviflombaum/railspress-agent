# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "shellwords"
require "stringio"
require "zlib"

module RailspressAgent
  module Archive
    BLOCK_SIZE = 512
    MAX_FILES = 2_000
    MAX_FILE_BYTES = 16 * 1024 * 1024
    MAX_TOTAL_BYTES = 64 * 1024 * 1024
    MAX_MANIFEST_BYTES = 1024 * 1024
    MANIFEST_NAME = Distribution::RELEASE_MANIFEST_NAME
    EXECUTABLE_MODES = [0o644, 0o755].freeze
    PACKAGE_PATTERNS = [
      "VERSION", "LICENSE", "bin/**/*", "lib/**/*", "scripts/*",
      "scripts/lib/**/*", "adapters/**/*", "docs/**/*", "templates/**/*"
    ].freeze
    PACKAGE_EXCLUDES = %w[
      scripts/build-release scripts/check-public-installer scripts/stage-domain-installer
    ].freeze
    PACKAGE_IGNORED_BASENAMES = %w[.DS_Store].freeze

    module_function

    def build(source_root:, output_directory:, version:, commit:, release: false)
      Distribution.validate_version!(version)
      if release && !RailspressAgent.stable_version?(version)
        raise InvalidReleaseError.new("stable release builds cannot use a prerelease version", exit_status: 4, code: "prerelease_not_publishable")
      end
      Distribution.validate_commit!(commit)
      source_root = File.realpath(source_root)
      version_file = File.read(File.join(source_root, "VERSION")).strip
      raise InvalidReleaseError.new("VERSION does not match #{version}", exit_status: 4, code: "version_mismatch") unless version_file == version
      validate_runtime_version!(source_root, version)
      validate_release_checkout!(source_root, version) if release

      files = package_files(source_root)
      validate_build_files!(files)
      root_name = Distribution.archive_root(version)
      manifest = release_manifest(source_root, files, version:, commit:)
      FileUtils.mkdir_p(output_directory)
      archive_path = File.join(output_directory, Distribution::ARCHIVE_NAME)
      checksums = File.join(output_directory, Distribution::CHECKSUMS_NAME)
      manifest_path = File.join(output_directory, MANIFEST_NAME)
      [archive_path, checksums, manifest_path].each do |path|
        if File.exist?(path) || File.symlink?(path)
          raise ConflictError.new("refusing to replace existing release asset: #{path}", exit_status: 5, code: "release_asset_conflict")
        end
      end
      published = []
      temporary = "#{archive_path}.tmp-#{Process.pid}"
      write_gzip_tar(temporary, root_name, source_root, files, manifest)
      published << publish_no_replace(temporary, archive_path)
      digest = Digest::SHA256.file(archive_path).hexdigest
      published << atomic_write(checksums, "#{digest}  #{Distribution::ARCHIVE_NAME}\n", 0o644)
      published << atomic_write(manifest_path, JSON.pretty_generate(manifest) + "\n", 0o644)
      { archive: archive_path, checksums:, manifest: manifest_path, sha256: digest }
    rescue StandardError
      Array(published).reverse_each do |path, device, inode|
        stat = File.lstat(path)
        File.unlink(path) if stat.file? && !stat.symlink? && stat.dev == device && stat.ino == inode
      rescue Errno::ENOENT
        nil
      end
      raise
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && File.exist?(temporary)
    end

    def package_files(source_root)
      paths = PACKAGE_PATTERNS.flat_map { |pattern| Dir.glob(File.join(source_root, pattern), File::FNM_DOTMATCH) }.uniq
      files = paths.select { |path| File.file?(path) || File.symlink?(path) }.sort
      files.filter_map do |path|
        relative = path.delete_prefix(source_root + File::SEPARATOR)
        next if PACKAGE_EXCLUDES.include?(relative)
        next if PACKAGE_IGNORED_BASENAMES.include?(File.basename(relative))
        raise InvalidReleaseError.new("package source must not be a symlink: #{relative}", exit_status: 4, code: "unsafe_package") if File.symlink?(path)
        validate_member_path!(relative, expected_root: nil)
        [relative, path]
      end
    end

    def release_manifest(source_root, files, version:, commit:)
      {
        "schema" => Distribution::SCHEMA_VERSION,
        "product" => Distribution::PRODUCT,
        "version" => version,
        "tag" => Distribution.release_tag(version),
        "commit" => commit,
        "minimum_ruby" => Distribution::MINIMUM_RUBY,
        "systems" => Distribution::SUPPORTED_SYSTEMS,
        "repository" => Distribution::REPOSITORY,
        "entrypoint" => "bin/railspress-agent",
        "files" => files.map do |relative, absolute|
          stat = File.stat(absolute)
          mode = stat.mode & 0o111 == 0 ? 0o644 : 0o755
          { "path" => relative, "mode" => mode, "size" => stat.size, "sha256" => Digest::SHA256.file(absolute).hexdigest }
        end
      }
    end

    def validate_and_extract(archive_path, destination:, expected_version:, expected_sha256: nil)
      Distribution.validate_version!(expected_version)
      if expected_sha256 && Digest::SHA256.file(archive_path).hexdigest != expected_sha256
        raise InvalidReleaseError.new("release archive checksum mismatch", exit_status: 4, code: "checksum_mismatch")
      end
      expected_root = Distribution.archive_root(expected_version)
      FileUtils.mkdir_p(destination, mode: 0o700)
      seen = {}
      normalized = {}
      total = 0
      extracted = []

      File.open(archive_path, "rb") do |compressed|
        gzip = Zlib::GzipReader.new(compressed)
        complete = false
        begin
          loop do
            header = gzip.read(BLOCK_SIZE)
            raise InvalidReleaseError.new("truncated tar header", exit_status: 4, code: "invalid_archive") unless header&.bytesize == BLOCK_SIZE
            if header == "\0" * BLOCK_SIZE
              second = gzip.read(BLOCK_SIZE)
              trailing = second == "\0" * BLOCK_SIZE ? gzip.read(1) : nil
              unless second == "\0" * BLOCK_SIZE && trailing.to_s.empty? && gzip.unused.to_s.empty?
                raise InvalidReleaseError.new("invalid tar terminator or trailing data", exit_status: 4, code: "invalid_archive")
              end
              complete = true
              break
            end

            entry = parse_header(header)
            path = entry.fetch(:path)
            validate_member_path!(path, expected_root:)
            canonical_name = path.unicode_normalize(:nfc).downcase
            if seen[path] || normalized[canonical_name]
              raise InvalidReleaseError.new("duplicate or colliding archive path: #{path}", exit_status: 4, code: "invalid_archive")
            end
            seen[path] = true
            normalized[canonical_name] = true
            raise InvalidReleaseError.new("archive contains too many files", exit_status: 4, code: "invalid_archive") if seen.length > MAX_FILES
            unless ["0", "\0"].include?(entry.fetch(:type))
              raise InvalidReleaseError.new("archive contains unsupported member type: #{path}", exit_status: 4, code: "invalid_archive")
            end
            size = entry.fetch(:size)
            raise InvalidReleaseError.new("archive member is too large: #{path}", exit_status: 4, code: "invalid_archive") if size > MAX_FILE_BYTES
            total += size
            raise InvalidReleaseError.new("archive expands beyond safety limit", exit_status: 4, code: "invalid_archive") if total > MAX_TOTAL_BYTES
            mode = entry.fetch(:mode) & 0o777
            unless (entry.fetch(:mode) & ~0o777).zero? && EXECUTABLE_MODES.include?(mode)
              raise InvalidReleaseError.new("archive member has unsafe mode: #{path}", exit_status: 4, code: "invalid_archive")
            end

            content = gzip.read(size)
            raise InvalidReleaseError.new("truncated archive member: #{path}", exit_status: 4, code: "invalid_archive") unless content&.bytesize == size
            padding = (BLOCK_SIZE - (size % BLOCK_SIZE)) % BLOCK_SIZE
            raise InvalidReleaseError.new("truncated archive padding", exit_status: 4, code: "invalid_archive") unless gzip.read(padding)&.bytesize == padding
            relative = path.delete_prefix(expected_root + "/")
            output = File.join(destination, path)
            ensure_extraction_path!(output, destination)
            FileUtils.mkdir_p(File.dirname(output), mode: 0o700)
            File.open(output, File::WRONLY | File::CREAT | File::EXCL, mode) { |file| file.write(content) }
            File.chmod(mode, output)
            extracted << [relative, output]
          end
        ensure
          finish_gzip(gzip, complete:)
        end
      end

      root = File.join(destination, expected_root)
      validate_extracted(root, expected_version:, extracted:)
      root
    rescue Zlib::GzipFile::Error, Zlib::Error, EOFError => error
      raise InvalidReleaseError.new("invalid compressed release archive: #{error.message}", exit_status: 4, code: "invalid_archive")
    end

    def validate_extracted(root, expected_version:, extracted: nil)
      root = File.expand_path(root)
      root_stat = File.lstat(root)
      unless root_stat.directory? && !root_stat.symlink? && root_stat.uid == Process.uid && (root_stat.mode & 0o077).zero?
        raise InvalidReleaseError.new("release root is not a safe directory", exit_status: 4, code: "invalid_release")
      end
      manifest_path = File.join(root, MANIFEST_NAME)
      if File.size(manifest_path) > MAX_MANIFEST_BYTES
        raise InvalidReleaseError.new("release manifest is too large", exit_status: 4, code: "invalid_release")
      end
      manifest = JSON.parse(File.read(manifest_path, MAX_MANIFEST_BYTES + 1))
      validate_manifest!(manifest, expected_version:)
      expected = manifest.fetch("files").to_h { |item| [item.fetch("path"), item] }
      expected_files = expected.keys + [MANIFEST_NAME]
      expected_directories = expected_files.each_with_object({}) do |relative, directories|
        components = relative.split("/")
        1.upto(components.length - 1) { |length| directories[components.first(length).join("/")] = true }
      end
      actual_files = []
      Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).each do |path|
        relative = path.delete_prefix(root + File::SEPARATOR)
        next if relative == "."

        stat = File.lstat(path)
        if stat.directory? && !stat.symlink?
          unless expected_directories[relative] && stat.uid == Process.uid && (stat.mode & 0o077).zero?
            raise InvalidReleaseError.new("release contains unexpected directory: #{relative}", exit_status: 4, code: "invalid_release")
          end
        elsif stat.file? && !stat.symlink?
          actual_files << relative
        else
          raise InvalidReleaseError.new("release contains unexpected filesystem entry: #{relative}", exit_status: 4, code: "invalid_release")
        end
      end
      unless actual_files.sort == expected_files.sort
        raise InvalidReleaseError.new("release file inventory mismatch", exit_status: 4, code: "invalid_release")
      end
      expected.each do |relative, item|
        path = File.join(root, relative)
        stat = File.lstat(path)
        unless stat.file? && !stat.symlink? && stat.nlink == 1 && stat.size == item.fetch("size") &&
            (stat.mode & 0o777) == item.fetch("mode") && Digest::SHA256.file(path).hexdigest == item.fetch("sha256")
          raise InvalidReleaseError.new("release file failed validation: #{relative}", exit_status: 4, code: "invalid_release")
        end
      end
      manifest
    rescue JSON::ParserError, KeyError, Errno::ENOENT => error
      raise InvalidReleaseError.new("invalid release manifest: #{error.message}", exit_status: 4, code: "invalid_release")
    end

    def validate_manifest!(manifest, expected_version:)
      unless manifest.is_a?(Hash) && manifest["schema"] == Distribution::SCHEMA_VERSION &&
          manifest["product"] == Distribution::PRODUCT && manifest["version"] == expected_version &&
          manifest["tag"] == Distribution.release_tag(expected_version) && manifest["repository"] == Distribution::REPOSITORY &&
          manifest["entrypoint"] == "bin/railspress-agent" && manifest["minimum_ruby"] == Distribution::MINIMUM_RUBY &&
          manifest["systems"] == Distribution::SUPPORTED_SYSTEMS && manifest["files"].is_a?(Array) &&
          Distribution::COMMIT_PATTERN.match?(manifest["commit"].to_s)
        raise InvalidReleaseError.new("release manifest contract mismatch", exit_status: 4, code: "invalid_release")
      end
      raise InvalidReleaseError.new("release manifest contains credential material", exit_status: 4, code: "invalid_release") if JSON.generate(manifest).match?(Distribution::TOKEN_SHAPE)
      if manifest["files"].length > MAX_FILES || manifest["files"].empty?
        raise InvalidReleaseError.new("invalid release file inventory size", exit_status: 4, code: "invalid_release")
      end
      seen = {}
      total = 0
      manifest["files"].each do |item|
        unless item.is_a?(Hash) && item.keys.sort == %w[mode path sha256 size]
          raise InvalidReleaseError.new("invalid release file record", exit_status: 4, code: "invalid_release")
        end
        path = item.fetch("path")
        validate_member_path!(path, expected_root: nil)
        canonical = path.unicode_normalize(:nfc).downcase
        if seen[canonical] || path == MANIFEST_NAME
          raise InvalidReleaseError.new("duplicate or reserved release file record: #{path}", exit_status: 4, code: "invalid_release")
        end
        seen[canonical] = true
        size = item.fetch("size")
        sha256 = item.fetch("sha256")
        unless EXECUTABLE_MODES.include?(item.fetch("mode")) && size.is_a?(Integer) && size.between?(0, MAX_FILE_BYTES) &&
            sha256.is_a?(String) && sha256.match?(/\A[a-f0-9]{64}\z/)
          raise InvalidReleaseError.new("invalid release file record: #{path}", exit_status: 4, code: "invalid_release")
        end
        total += size
        if total > MAX_TOTAL_BYTES
          raise InvalidReleaseError.new("release file inventory exceeds safety limit", exit_status: 4, code: "invalid_release")
        end
      end
      manifest
    end

    def write_gzip_tar(path, root_name, source_root, files, manifest)
      File.open(path, "wb", 0o600) do |raw|
        gzip = Zlib::GzipWriter.new(raw, Zlib::BEST_COMPRESSION)
        gzip.mtime = 0
        gzip.orig_name = ""
        files.each do |relative, absolute|
          content = File.binread(absolute)
          mode = File.stat(absolute).mode & 0o111 == 0 ? 0o644 : 0o755
          write_tar_file(gzip, "#{root_name}/#{relative}", content, mode)
        end
        write_tar_file(gzip, "#{root_name}/#{MANIFEST_NAME}", JSON.pretty_generate(manifest) + "\n", 0o644)
        gzip.write("\0" * (BLOCK_SIZE * 2))
        gzip.close
      end
      File.chmod(0o644, path)
    end

    def write_tar_file(io, path, content, mode)
      io.write(tar_header(path, mode, content.bytesize))
      io.write(content)
      padding = (BLOCK_SIZE - (content.bytesize % BLOCK_SIZE)) % BLOCK_SIZE
      io.write("\0" * padding)
    end

    def tar_header(path, mode, size)
      name, prefix = split_ustar_path(path)
      fields = [
        fixed(name, 100), octal(mode, 8), octal(0, 8), octal(0, 8), octal(size, 12), octal(0, 12),
        " " * 8, "0", "\0" * 100, "ustar\0", "00", fixed("root", 32), fixed("root", 32),
        octal(0, 8), octal(0, 8), fixed(prefix, 155), "\0" * 12
      ]
      header = fields.join
      raise "invalid tar header size" unless header.bytesize == BLOCK_SIZE
      checksum = header.bytes.sum
      header[148, 8] = format("%06o\0 ", checksum)
      header
    end

    def parse_header(header)
      checksum_text = header.byteslice(148, 8).to_s.delete("\0 ")
      unless checksum_text.match?(/\A[0-7]+\z/)
        raise InvalidReleaseError.new("invalid tar checksum field", exit_status: 4, code: "invalid_archive")
      end
      stored = checksum_text.to_i(8)
      copy = header.dup
      copy[148, 8] = " " * 8
      raise InvalidReleaseError.new("tar header checksum mismatch", exit_status: 4, code: "invalid_archive") unless stored == copy.bytes.sum
      unless header.byteslice(257, 6) == "ustar\0" && header.byteslice(263, 2) == "00"
        raise InvalidReleaseError.new("unsupported tar format", exit_status: 4, code: "invalid_archive")
      end
      name = cstring(header.byteslice(0, 100))
      prefix = cstring(header.byteslice(345, 155))
      path = prefix.empty? ? name : "#{prefix}/#{name}"
      path = path.dup.force_encoding(Encoding::UTF_8)
      { path:, mode: parse_octal(header.byteslice(100, 8)), size: parse_octal(header.byteslice(124, 12)), type: header.byteslice(156, 1) }
    end

    def validate_member_path!(path, expected_root:)
      unless path.is_a?(String) && !path.empty? && path.bytesize <= 255 && path.valid_encoding? &&
          !path.start_with?(File::SEPARATOR) && !path.include?("\\") && !path.match?(/[\x00-\x1f\x7f]/)
        raise InvalidReleaseError.new("unsafe archive path: #{path.inspect}", exit_status: 4, code: "invalid_archive")
      end
      components = path.split("/", -1)
      if components.any? { |component| component.empty? || component == "." || component == ".." }
        raise InvalidReleaseError.new("unsafe archive path: #{path}", exit_status: 4, code: "invalid_archive")
      end
      if expected_root && (components.length < 2 || components.first != expected_root)
        raise InvalidReleaseError.new("unexpected archive root: #{path}", exit_status: 4, code: "invalid_archive")
      end
      path
    end

    def ensure_extraction_path!(path, destination)
      expanded = File.expand_path(path)
      root = File.expand_path(destination)
      unless expanded.start_with?(root + File::SEPARATOR)
        raise InvalidReleaseError.new("archive path escapes staging root", exit_status: 4, code: "invalid_archive")
      end
    end

    def split_ustar_path(path)
      return [path, ""] if path.bytesize <= 100
      positions = path.enum_for(:scan, /\//).map { Regexp.last_match.begin(0) }
      split = positions.reverse.find { |index| path.byteslice(0, index).bytesize <= 155 && path.byteslice(index + 1..).bytesize <= 100 }
      raise InvalidReleaseError.new("path cannot fit ustar header: #{path}", exit_status: 4, code: "unsafe_package") unless split
      [path.byteslice(split + 1..), path.byteslice(0, split)]
    end

    def fixed(value, length)
      value.b.ljust(length, "\0")
    end

    def octal(value, length)
      format("%0#{length - 1}o\0", value)
    end

    def cstring(value)
      value.to_s.split("\0", 2).first
    end

    def parse_octal(value)
      text = cstring(value).strip
      return 0 if text.empty?
      raise InvalidReleaseError.new("invalid tar numeric field", exit_status: 4, code: "invalid_archive") unless text.match?(/\A[0-7]+\z/)
      text.to_i(8)
    end

    def finish_gzip(gzip, complete:)
      return gzip.finish if complete

      # Ruby warns when an intentionally rejected stream is closed before EOF.
      # Reading to EOF here would reintroduce decompression-bomb exposure.
      verbosity = $VERBOSE
      $VERBOSE = nil
      gzip.finish
    ensure
      $VERBOSE = verbosity if defined?(verbosity)
    end

    def validate_release_checkout!(root, version)
      status = `git -C #{Shellwords.escape(root)} status --porcelain --untracked-files=all`
      raise InvalidReleaseError.new("release build requires a clean checkout", exit_status: 4, code: "dirty_checkout") unless $?.success? && status.empty?
      tag = `git -C #{Shellwords.escape(root)} describe --exact-match --tags HEAD`.strip
      raise InvalidReleaseError.new("release tag must be #{Distribution.release_tag(version)}", exit_status: 4, code: "tag_mismatch") unless $?.success? && tag == Distribution.release_tag(version)
    end

    def validate_runtime_version!(source_root, version)
      path = File.join(source_root, "lib", "railspress_agent", "version.rb")
      return unless File.exist?(path)

      stat = File.lstat(path)
      unless stat.file? && !stat.symlink? && stat.size <= MAX_FILE_BYTES
        raise InvalidReleaseError.new("runtime version source is unsafe", exit_status: 4, code: "version_mismatch")
      end
      declarations = File.read(path).scan(/^\s*VERSION\s*=\s*["']([^"']+)["']\s*$/).flatten
      return if declarations == [version]

      raise InvalidReleaseError.new("runtime VERSION does not match #{version}", exit_status: 4, code: "version_mismatch")
    end

    def validate_build_files!(files)
      if files.empty? || files.length > MAX_FILES - 1
        raise InvalidReleaseError.new("package contains an invalid number of files", exit_status: 4, code: "unsafe_package")
      end
      total = 0
      files.each do |relative, absolute|
        size = File.size(absolute)
        if size > MAX_FILE_BYTES
          raise InvalidReleaseError.new("package source is too large: #{relative}", exit_status: 4, code: "unsafe_package")
        end
        total += size
        if total > MAX_TOTAL_BYTES
          raise InvalidReleaseError.new("package expands beyond safety limit", exit_status: 4, code: "unsafe_package")
        end
        content = File.binread(absolute).force_encoding(Encoding::UTF_8).scrub
        if content.match?(Distribution::TOKEN_SHAPE)
          raise InvalidReleaseError.new("package source contains credential material: #{relative}", exit_status: 4, code: "unsafe_package")
        end
      end
    end

    def atomic_write(path, content, mode)
      temporary = "#{path}.tmp-#{Process.pid}"
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, mode) { |file| file.write(content) }
      File.chmod(mode, temporary)
      publish_no_replace(temporary, path)
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && File.exist?(temporary)
    end

    def publish_no_replace(temporary, destination)
      File.link(temporary, destination)
      stat = File.lstat(destination)
      File.unlink(temporary)
      [destination, stat.dev, stat.ino]
    rescue Errno::EEXIST
      raise ConflictError.new("refusing to replace existing release asset: #{destination}", exit_status: 5, code: "release_asset_conflict")
    end
  end
end
