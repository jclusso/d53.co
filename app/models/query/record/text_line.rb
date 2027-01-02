# A record as one line of text: its owner, TTL, type and value with a tab
# between each.
module Query::Record::TextLine
  # What makes up each type's value, in the order zone files use. Zone
  # files only note a DNSKEY's key tag in a comment, so it comes last.
  VALUE_KEYS = {
    'A' => %w[address],
    'AAAA' => %w[address],
    'CAA' => %w[flag property_tag property_value],
    'CERT' => %w[certtype keytag algorithm cert],
    'CNAME' => %w[name],
    'DNSKEY' => %w[flags protocol algorithm key key_tag],
    'DS' => %w[key_tag algorithm digest_type digest],
    'HINFO' => %w[data],
    'HTTPS' => %w[priority target params],
    'MX' => %w[preference exchange],
    'NAPTR' => %w[order preference flags service regexp replacement],
    'NS' => %w[name],
    'PTR' => %w[name],
    'SOA' => %w[mname rname serial refresh retry expire minimum],
    'SRV' => %w[priority weight port target],
    'SSHFP' => %w[algorithm fingerprint_type fingerprint],
    'SVCB' => %w[priority target params],
    'TLSA' => %w[usage selector matching_type data],
    'TXT' => %w[strings],
    'URI' => %w[priority weight target]
  }.freeze

  def to_line
    [owner, self['ttl'], type, text_value].map { escape(_1.to_s) }.join("\t")
  end

  private

  def text_value
    return self['strings'].join if type == 'TXT'

    VALUE_KEYS.fetch(type).map { |key| text_part(key) }.join(' ')
  end

  def text_part(key)
    value = self[key]
    case key
    when 'address' then value.downcase
    when 'params'
      value.map { |name, part| part == true ? name : "#{name}=#{part}" }.join(' ')
    when 'cert', 'key' # wrapped base64
      value.to_s.delete("\n")
    when 'exchange', 'name' # a root name is stored without its dot
      value.presence || '.'
    else
      value.to_s.match?(/\A\z|\s/) ? "\"#{value}\"" : value
    end
  end

  # A value can hold anything, including line breaks that would look like more
  # records and codes that control a terminal. DNS writes those bytes as \DDD.
  def escape(text)
    text.gsub(/[[:cntrl:]]/) do |character|
      character.bytes.map { |byte| format('\\%03d', byte) }.join
    end
  end
end
