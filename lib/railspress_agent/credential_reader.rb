# frozen_string_literal: true

require "stringio"

module RailspressAgent
  class CredentialReader
    def initialize(context:, uid: Process.uid)
      @context = context
      @uid = uid
    end

    def read
      path = @context.canonical_token_path
      validate_directories!(path)
      before = File.lstat(path)
      validate_file_stat!(before, path)

      flags = File::RDONLY
      flags |= File::NOFOLLOW if File.const_defined?(:NOFOLLOW)
      File.open(path, flags) do |file|
        after = file.stat
        invalid!("token file changed while opening: #{path}") unless [before.dev, before.ino] == [after.dev, after.ino]
        raw = file.read(TokenInput::MAX_BYTES + 1) || "".b
        invalid!("token file is too large: #{path}") if raw.bytesize > TokenInput::MAX_BYTES || !file.eof?
        TokenInput.read(StringIO.new(raw), type: :api)
      end
    rescue Errno::ENOENT
      raise CredentialError.new("token file does not exist: #{path}", exit_status: 3, code: "token_not_found")
    rescue CredentialError
      raise
    rescue SystemCallError => error
      invalid!("cannot read token file safely: #{error.message}")
    end

    private

    def validate_directories!(path)
      managed = File.join(@context.home, ".railspress")
      parent = File.dirname(path)
      invalid!("token path is outside managed storage: #{path}") unless parent == managed || parent.start_with?(managed + File::SEPARATOR)

      current = managed
      relative = parent.delete_prefix(managed).split(File::SEPARATOR).reject(&:empty?)
      [current, *relative.map { |part| current = File.join(current, part) }].each do |directory|
        stat = File.lstat(directory)
        invalid!("token directory must be a private current-user-owned non-symlink directory: #{directory}") unless
          stat.directory? && !stat.symlink? && stat.uid == @uid && (stat.mode & 0o077).zero?
      end
    end

    def validate_file_stat!(stat, path)
      invalid!("token file must be a regular non-symlink file: #{path}") unless stat.file? && !stat.symlink?
      invalid!("token file is not owned by the current user: #{path}") unless stat.uid == @uid
      invalid!("token file must have mode 0600: #{path}") unless (stat.mode & 0o777) == 0o600
      invalid!("token file has multiple hard links: #{path}") unless stat.nlink == 1
    end

    def invalid!(message)
      raise CredentialError.new(message, exit_status: 2, code: "invalid_credential")
    end
  end
end
