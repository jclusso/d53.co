# A single record from an answer, described as the labelled fields to display.
class Query::Record
  include TextLine

  Field = Data.define(:label, :values, :format, :lookup, :note) do
    def initialize(label:, values:, format: :text, lookup: nil, note: nil)
      super(label:, values: Array(values), format:, lookup:, note:)
    end
  end

  # Types with too many or too long values to read as a row.
  DETAILED_TYPES = %w[CERT DNSKEY DS HTTPS NAPTR SOA SSHFP SVCB TLSA].freeze
  # Types that only fit a phone with one field per line.
  STACKED_TYPES = %w[CAA MX SRV TXT URI].freeze

  DNSKEY_FLAGS = {
    256 => 'zone signing key', 257 => 'key signing key'
  }.freeze
  SSHFP_ALGORITHMS = {
    1 => 'RSA', 2 => 'DSA', 3 => 'ECDSA', 4 => 'Ed25519', 6 => 'Ed448'
  }.freeze
  SSHFP_FINGERPRINT_TYPES = { 1 => 'SHA-1', 2 => 'SHA-256' }.freeze
  SVC_PARAMS = {
    'alpn' => 'Protocols', 'no-default-alpn' => 'No default protocol',
    'mandatory' => 'Mandatory keys', 'port' => 'Port',
    'ipv4hint' => 'IPv4 hints', 'ipv6hint' => 'IPv6 hints',
    'ech' => 'ECH config', 'dohpath' => 'DoH path'
  }.freeze
  TLSA_USAGES = {
    0 => 'PKIX-TA', 1 => 'PKIX-EE', 2 => 'DANE-TA', 3 => 'DANE-EE'
  }.freeze
  TLSA_SELECTORS = { 0 => 'full certificate', 1 => 'public key' }.freeze
  TLSA_MATCHING_TYPES = {
    0 => 'exact match', 1 => 'SHA-256', 2 => 'SHA-512'
  }.freeze
  NAMES = %w[owner name exchange target mname rname replacement].freeze
  NAPTR_LOOKUPS = { 's' => 'SRV', 'a' => 'A' }.freeze

  def initialize(attributes)
    @attributes = attributes
  end

  def type = @attributes['type']
  def owner = @attributes['owner']
  def target = @attributes['name']
  def detailed? = DETAILED_TYPES.include?(type)
  def stacked? = STACKED_TYPES.include?(type)

  def fields
    @fields ||= [
      *type_fields, (duration('TTL', 'ttl') if @attributes.key?('ttl'))
    ].compact
  end

  # What makes this a different record from another. Names ignore case, but the
  # target of a URI record is a URL.
  def identity
    names = type == 'URI' ? %w[owner] : NAMES
    @attributes.except('ttl').to_h do |key, value|
      [key, names.include?(key) ? value.to_s.downcase : value]
    end
  end

  def sort_key
    case type
    when 'MX' then integers('preference')
    when 'NAPTR' then integers('order', 'preference')
    when 'HTTPS', 'SVCB' then integers('priority')
    when 'SRV', 'URI'
      priority, weight = integers('priority', 'weight')
      [priority, -weight]
    else []
    end
  end

  private

  def type_fields
    case type
    when 'A', 'AAAA'
      [text('Address', self['address'].downcase, lookup: 'PTR')]
    when 'CAA' then caa_fields
    when 'CERT'
      [
        text('Certificate type', self['certtype']),
        text('Algorithm', self['algorithm']),
        plain('Key tag', self['keytag']),
        text('Certificate', self['cert']&.delete("\n"))
      ]
    when 'CNAME' then [name('Points to', self['name'])]
    when 'DNSKEY'
      [
        plain('Flags', self['flags'], DNSKEY_FLAGS),
        text('Algorithm', self['algorithm']),
        plain('Key tag', self['key_tag']),
        plain('Protocol', self['protocol']),
        text('Public key', self['key']&.delete("\n"))
      ]
    when 'DS'
      [
        plain('Key tag', self['key_tag']),
        text('Algorithm', self['algorithm']),
        text('Digest type', self['digest_type']),
        text('Digest', self['digest'])
      ]
    when 'HTTPS', 'SVCB' then service_fields
    when 'MX'
      [
        plain('Preference', self['preference']),
        name('Host', self['exchange'], root: 'does not accept mail')
      ]
    when 'NAPTR' then naptr_fields
    when 'NS', 'PTR' then [name('Host', self['name'])]
    when 'SOA' then soa_fields
    when 'SRV'
      [
        plain('Priority', self['priority']),
        plain('Weight', self['weight']),
        plain('Port', self['port']),
        name('Target', self['target'], root: 'service not offered')
      ]
    when 'SSHFP'
      [
        plain('Algorithm', self['algorithm'], SSHFP_ALGORITHMS),
        plain('Hash', self['fingerprint_type'], SSHFP_FINGERPRINT_TYPES),
        text('Fingerprint', self['fingerprint'])
      ]
    when 'TLSA'
      [
        plain('Usage', self['usage'], TLSA_USAGES),
        plain('Selector', self['selector'], TLSA_SELECTORS),
        plain('Matching type', self['matching_type'], TLSA_MATCHING_TYPES),
        text('Data', self['data'])
      ]
    when 'TXT' then [txt_field]
    when 'URI'
      [
        plain('Priority', self['priority']),
        plain('Weight', self['weight']),
        text('Target', self['target'])
      ]
    else
      @attributes.except('type', 'owner', 'ttl').map do |key, value|
        text(key.humanize, value)
      end
    end
  end

  # The oldest stored queries named these `flags`, `tag` and `value`.
  def caa_fields
    flag = (self['flag'] || self['flags']).to_i
    [
      plain('Flags', flag, { 128 => 'critical' }),
      plain('Tag', self['property_tag'] || self['tag']),
      text('Value', self['property_value'] || self['value'])
    ]
  end

  def naptr_fields
    flags = self['flags']
    lookup = NAPTR_LOOKUPS.fetch(flags.downcase, 'NAPTR')
    [
      plain('Order', self['order']),
      plain('Preference', self['preference']),
      plain('Flags', flags.presence || 'none'),
      text('Service', self['service'].presence || 'none'),
      (text('Regexp', self['regexp']) if self['regexp'].present?),
      name('Replacement', self['replacement'], root: 'none', lookup: lookup)
    ].compact
  end

  def service_fields
    alias_mode = self['priority'].zero?
    [
      plain('Priority', self['priority'], { 0 => 'alias' }),
      name(
        'Target', self['target'],
        root: alias_mode ? 'not available' : 'same name',
        lookup: alias_mode ? type : 'A'
      ),
      *self['params'].map { |key, value| service_param(key, value) }
    ]
  end

  def service_param(key, value)
    label = SVC_PARAMS.fetch(key, key)
    case key
    when 'ipv4hint', 'ipv6hint'
      text(label, value.split(','), lookup: 'PTR')
    when 'alpn', 'mandatory', 'port'
      plain(label, value.gsub(',', ', '))
    else
      value == true ? plain(label, 'yes') : text(label, value)
    end
  end

  def soa_fields
    [
      name('Primary server', self['mname']),
      text('Contact', mailbox(self['rname'])),
      text('Serial', self['serial']),
      duration('Refresh', 'refresh'),
      duration('Retry', 'retry'),
      duration('Expire', 'expire'),
      duration('Minimum TTL', 'minimum')
    ]
  end

  def txt_field
    strings = self['strings']
    note = "#{strings.size} strings joined" if strings.many?
    text('Value', strings.join, note: note)
  end

  # The first unescaped dot in an SOA contact stands for the @. Bytes that can't
  # be printed stay in their escaped \DDD form.
  def mailbox(name)
    name.sub(/\A((?:\\.|[^\\.])+)\./, '\1@').gsub(/\\(\D)/, '\1')
  end

  def [](key)
    @attributes[key]
  end

  def integers(*keys)
    @attributes.values_at(*keys).map(&:to_i)
  end

  def text(label, values, **options)
    Field.new(label:, values:, **options)
  end

  def name(label, value, root: nil, lookup: 'A')
    return text(label, value, lookup: lookup) unless ['', '.'].include?(value)

    Field.new(label:, values: '.', format: :plain, note: root)
  end

  def plain(label, value, notes = {})
    Field.new(label:, values: value, format: :plain, note: notes[value])
  end

  def duration(label, key)
    Field.new(label:, values: self[key], format: :duration)
  end
end
