# What a visitor asked to look up: one lookup, or a page of several when the
# type is "All".
class Search
  include ActiveModel::Model

  ALL = 'All'

  attr_accessor :domain, :type, :server, :session_id
  alias_method :domain_name=, :domain=

  validate :lookup_is_valid

  # Starts from what was used last.
  def self.after(entries)
    latest = entries.first
    new(type: latest&.type || 'A', server: latest&.server || 'Cloudflare')
  end

  def all_records? = ALL.casecmp?(type.to_s)

  # How many lookups this counts as.
  def cost
    all_records? ? Overview::TYPES.size : 1
  end

  # Returns the saved query or group, or nil when there is nothing valid to run.
  def run
    return unless valid?
    return Overview.look_up!(query) if all_records?

    query.do_dns_lookup!
    query.save
    query
  end

  private

  def query
    @query ||= Query.new(
      domain: domain, type: all_records? ? 'A' : type, server: server,
      session_id: session_id
    )
  end

  def lookup_is_valid
    query.errors.each { |error| errors.import(error) } if query.invalid?
  end
end
