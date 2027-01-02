# == Schema Information
#
# Table name: queries
#
#  id             :uuid             not null, primary key
#  dnssec_failed  :boolean
#  domain         :string
#  duration       :integer
#  results        :json             not null
#  server         :string
#  server_ip      :string
#  type           :string
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  query_group_id :uuid
#  session_id     :string
#
# Indexes
#
#  index_queries_on_query_group_id             (query_group_id) WHERE (query_group_id IS NOT NULL)
#  index_queries_on_session_id_and_created_at  (session_id,created_at DESC)
#
# Foreign Keys
#
#  fk_rails_...  (query_group_id => query_groups.id)
#
class Query < ApplicationRecord
  include SessionHistory

  self.inheritance_column = nil

  SERVERS = {
    'Cloudflare': '1.1.1.1',
    'Google': '8.8.8.8',
    'Quad9': '9.9.9.9',
    'OpenDNS': '208.67.222.222',
    'Comodo': '8.26.56.26',
    'CleanBrowsing': '185.228.168.9',
    'Neustar': '156.154.70.5',
    'AdGuard': '94.140.14.140',
    'Dyn': '216.146.35.35',
  }.freeze
  # Asks the domain's own nameservers, so it has no address of its own.
  AUTHORITATIVE = 'Authoritative'
  SERVER_NAMES = [*SERVERS.keys.map(&:to_s), AUTHORITATIVE].freeze
  TYPES = %w[
    A AAAA ANY CAA CERT CNAME DNSKEY DS HTTPS MX NAPTR NS PTR SOA SRV SSHFP SVCB
    TLSA TXT URI
  ].freeze

  MAX_DOMAIN_LENGTH = 253
  MAX_LABEL_LENGTH = 63

  # Set when the lookup was made as part of a page of several.
  belongs_to :query_group, optional: true

  validates_presence_of :domain
  validates_presence_of :server, message: "must be one of #{SERVER_NAMES.to_sentence(last_word_connector: ' or ')}"
  validates_presence_of :type, message: "must be one of #{TYPES.to_sentence(last_word_connector: ' or ')}"
  validate :domain_is_a_dns_name, if: -> { domain.present? }

  scope :ungrouped, -> { where(query_group_id: nil) }

  def self.authoritative?(server)
    server.to_s.casecmp?(AUTHORITATIVE)
  end

  def domain=(value)
    return unless value.present?

    cleaned_value = value.
      unicode_normalize. # accents can arrive as separate characters
      gsub(/[[:space:]]/, '').
      tr('。．｡', '.'). # normalize the dots internationalized names allow
      sub(%r{\A(\w+:)?//}, ''). # remove protocol
      sub(%r{[/?#].*\z}, ''). # remove path, query, and fragment
      sub(/\A.*@/, ''). # remove user info
      sub(/\A\[(.+)\](:\d*)?\z/, '\1'). # unwrap IPv6 addresses
      sub(/\A([^:]+):\d*\z/, '\1'). # remove port, but leave IPv6 addresses
      gsub(/\A\.+|\.\z/, ''). # remove leading periods and a trailing one
      downcase

    super(cleaned_value)
  end
  alias_method :domain_name=, :domain=

  def server=(value)
    name = SERVER_NAMES.find { |server_name| server_name.casecmp?(value) }
    return unless name

    super(name)
    self.server_ip = SERVERS[name.to_sym]
  end

  def type=(value)
    cleaned_value = value.to_s.upcase
    return unless TYPES.include?(cleaned_value)

    super(cleaned_value)
  end

  def authoritative?
    self.class.authoritative?(server)
  end

  def do_dns_lookup!
    dns_lookup = authoritative? ? DNSTrace.new : DNSLookup.new(server_ip)
    self.results = dns_lookup.run(domain, type)
    self.duration = dns_lookup.duration
    self.dnssec_failed = dns_lookup.dnssec_failed
    self
  end

  # Stores a lookup that was given up on.
  def fail_dns_lookup(status, duration: nil)
    self.results = { json: { status: status, from: server_ip } }
    self.duration = duration
  end

  def answer
    Answer.new(self)
  end

  def ip_address?
    IPAddr.new(domain).present?
  rescue IPAddr::Error
    false
  end

  def redirect_params
    { domain_name: domain, type: type.downcase, server: server.downcase }
  end

  private

  # DNS limits apply to the name as sent, which is punycode for
  # internationalized names.
  def domain_is_a_dns_name
    # Checked first because encoding a very long name is slow.
    return add_domain_too_long if domain.length > MAX_DOMAIN_LENGTH

    name = SimpleIDN.to_ascii(domain)
    labels = name.split('.', -1)

    if name.match?(/[[:cntrl:]\\]/)
      errors.add(:domain, :invalid)
    elsif labels.empty? || labels.any?(&:empty?)
      errors.add(:domain, "can't have an empty label")
    elsif labels.any? { |label| label.length > MAX_LABEL_LENGTH }
      errors.add(:domain, "can't have a label over #{MAX_LABEL_LENGTH} characters")
    elsif name.length > MAX_DOMAIN_LENGTH
      add_domain_too_long
    end
  end

  def add_domain_too_long
    errors.add(:domain, :too_long, count: MAX_DOMAIN_LENGTH)
  end
end
