# What a visitor asked to look up: one lookup, or a page of several when the
# type or the server is "All".
class Search
  include ActiveModel::Model

  ALL = 'All'

  attr_accessor :domain, :type, :server, :session_id
  alias_method :domain_name=, :domain=

  validate :lookup_is_valid
  validate :one_type_or_server

  # Starts from what was used last, except that a comparison of every server is a
  # one-off and the server goes back to the one before it.
  def self.after(entries)
    latest = entries.first
    server = entries.map(&:server).find { |name| name != ALL }
    new(type: latest&.type || 'A', server: server || 'Cloudflare')
  end

  def all_records? = ALL.casecmp?(type.to_s)
  def all_servers? = ALL.casecmp?(server.to_s)

  # How many lookups this counts as. Asking for everything runs none.
  def cost
    if all_records? == all_servers? then 1
    elsif all_records? then Overview::TYPES.size
    else Comparison::SERVERS.size
    end
  end

  # Returns the saved query or group, or nil when there is nothing valid to run.
  def run
    return unless valid?
    return Overview.look_up!(query) if all_records?
    return Comparison.look_up!(query) if all_servers?

    query.do_dns_lookup!
    query.save
    query
  end

  private

  def query
    @query ||= Query.new(
      domain: domain, type: all_records? ? 'A' : type,
      server: all_servers? ? 'Cloudflare' : server, session_id: session_id
    )
  end

  def lookup_is_valid
    query.errors.each { |error| errors.import(error) } if query.invalid?
  end

  def one_type_or_server
    return unless all_records? && all_servers?

    errors.add(
      :base, 'Choose one record type or one server. ' \
             "All records can't be looked up on all servers at once."
    )
  end
end
