# frozen_string_literal: true

module RailspressAgent
  VERSION = "0.2.1"

  SEMVER_PATTERN = /\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z/
  MAX_VERSION_BYTES = 128

  def self.valid_version?(value)
    value.is_a?(String) && value.bytesize <= MAX_VERSION_BYTES && SEMVER_PATTERN.match?(value)
  end

  def self.version_major(value)
    match = SEMVER_PATTERN.match(value.to_s)
    match && match[1].to_i
  end

  def self.stable_version?(value)
    match = SEMVER_PATTERN.match(value.to_s)
    match && match[4].nil?
  end
end
