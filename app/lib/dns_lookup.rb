class DNSLookup
  # The start of a UTF-8 character whose remaining bytes are missing.
  SPLIT_CHARACTER = /(?:[\xC2-\xDF]|[\xE0-\xEF][\x80-\xBF]?|[\xF0-\xF4][\x80-\xBF]{0,2})\z/n

  attr_reader :duration, :dnssec_failed

  def initialize(server)
    @server = server
  end

  def run(domain, type)
    start_time = Time.monotonic_now
    resolver ||= Dnsruby::Resolver.new(do_caching: false, nameserver: @server)
    domain = IPAddr.new(domain).reverse if type == 'PTR' && is_ip?(domain)
    response = resolver.query(domain, type)

    {
      json: {
        status: response.rcode.to_s,
        from: @server,
        answer: (response.answer.present? ? format_answer(response.answer) : nil)
      }.compact,
      zone: to_text(response)
    }.compact
  rescue Dnsruby::NXDomain => e
    # an alias pointing to a name that doesn't exist still returns the CNAME
    answer = format_answer(e.response.answer).presence
    {
      json: { status: 'NXDOMAIN', from: @server, answer: answer }.compact,
      zone: to_text(e.response)
    }
  rescue Dnsruby::ServFail => e
    # the nameserver will return SERVFAIL if DNSSEC validation fails. we then
    # set `dnssec` to true because that tells the server that we want the raw
    # data to validate ourselves.
    if !resolver.dnssec
      resolver.dnssec = true
      @dnssec_failed = true
      retry
    end

    { json: { status: 'SERVFAIL', from: @server }, zone: to_text(e.response) }
  rescue Dnsruby::ResolvTimeout
    { json: { status: 'TIMEOUT', from: @server } }
  rescue Dnsruby::NotImp, Dnsruby::Refused, Dnsruby::FormErr => e
    { json: { status: e.response.rcode.to_s, from: @server }, zone: to_text(e.response) }
  rescue Dnsruby::ResolvError
    { json: { status: 'OTHER ERROR', from: @server } }
  ensure
    @duration = (Time.monotonic_now - start_time) * 1000
  end

  private

  def format_answer(answers)
    answers.map do |answer|
      hash = { type: answer.type.to_s }
      case answer
      when Dnsruby::RR::IN::A, Dnsruby::RR::IN::AAAA
        hash[:address] = answer.address.to_s
      when Dnsruby::RR::IN::CAA
        hash.merge!(
          flag: answer.flag.to_i,
          property_tag: answer.property_tag,
          property_value: to_text(answer.property_value)
        )
      when Dnsruby::RR::IN::CERT
        hash.merge!(
          algorithm: answer.alg&.to_s,
          cert: encode_as_b64(answer.cert),
          certtype: answer.certtype&.to_s,
          keytag: answer.keytag
        )
      when Dnsruby::RR::IN::CNAME
        hash[:name] = answer.domainname.to_s
      when Dnsruby::RR::IN::DNSKEY
        hash.merge!(
          algorithm: answer.algorithm&.to_s,
          flags: answer.flags,
          key: encode_as_b64(answer.key.to_s),
          key_tag: answer.key_tag,
          protocol: answer.protocol
        )
      when Dnsruby::RR::IN::DS
        hash.merge!(
          algorithm: answer.algorithm&.to_s,
          digest: answer.digest,
          digest_type: answer.digest_type&.to_s,
          key_tag: answer.key_tag
        )
      when Dnsruby::RR::IN::HINFO
        hash[:data] = to_text(answer.cpu)
      when Dnsruby::RR::IN::HTTPS, Dnsruby::RR::IN::SVCB
        hash.merge!(
          priority: answer.priority,
          target: name_or_root(answer.target),
          params: format_params(answer.params_to_hash)
        )
      when Dnsruby::RR::IN::MX
        hash[:exchange] = answer.exchange.to_s
        hash[:preference] = answer.preference
      when Dnsruby::RR::IN::NAPTR
        hash.merge!(
          order: answer.order,
          preference: answer.preference,
          flags: to_text(answer.flags),
          service: to_text(answer.service),
          regexp: to_text(answer.regexp),
          replacement: name_or_root(answer.replacement)
        )
      when Dnsruby::RR::IN::NS
        hash[:name] = answer.domainname.to_s
      when Dnsruby::RR::IN::PTR
        hash[:name] = answer.domainname.to_s
      when Dnsruby::RR::IN::SOA
        hash.merge!(
          expire: answer.expire,
          minimum: answer.minimum,
          mname: answer.mname&.to_s,
          refresh: answer.refresh,
          retry: answer.retry,
          rname: answer.rname&.to_s,
          serial: answer.serial,
        )
      when Dnsruby::RR::IN::SRV
        hash.merge!(
          priority: answer.priority,
          weight: answer.weight,
          port: answer.port,
          target: name_or_root(answer.target)
        )
      when Dnsruby::RR::IN::SSHFP
        hash.merge!(
          algorithm: answer.alg.code,
          fingerprint_type: answer.fptype.code,
          fingerprint: answer.fp.unpack1('H*')
        )
      when Dnsruby::RR::IN::TLSA
        hash.merge!(
          usage: answer.usage,
          selector: answer.selector,
          matching_type: answer.matching_type,
          data: answer.databin.unpack1('H*')
        )
      when Dnsruby::RR::IN::TXT
        hash[:strings] = to_texts(answer.strings)
      when Dnsruby::RR::IN::URI
        hash.merge!(
          priority: answer.priority,
          target: to_text(answer.target),
          weight: answer.weight
        )
      end
      next if hash.keys.count == 1

      hash.merge(owner: answer.name.to_s, ttl: answer.ttl)
    end.compact
  end

  # a key without a value, such as `no-default-alpn`, is on when present
  def format_params(params)
    params.transform_values { |value| value.nil? || to_text(value) }
  end

  def name_or_root(name)
    name.to_s.presence || '.'
  end

  # DNS strings are bytes in any encoding, but JSON only holds UTF-8
  def to_text(value)
    value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # TXT values are cut every 255 bytes, which can split a character in two. Its
  # first bytes move to the next string so the character stays whole.
  def to_texts(strings)
    *firsts, last = strings
    rest = ''.b
    texts = firsts.map do |string|
      bytes = rest + string.b
      rest = bytes.slice!(SPLIT_CHARACTER) || ''.b
      to_text(bytes)
    end
    [*texts, to_text(rest + last.to_s.b)]
  end

  def encode_as_b64(string)
    return unless string

    Base64.encode64(string).strip
  end

  def is_ip?(ip)
    IPAddr.new(ip)
  rescue IPAddr::InvalidAddressError
    false
  end
end
