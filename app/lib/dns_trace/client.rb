# Sends every query of one trace, within the limits on where they go, how many
# there are and how long they take. Nothing else in a trace touches the network.
class DNSTrace::Client
  # A nameserver that gave no usable answer, and why.
  class Failure < StandardError
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("The nameserver failed: #{reason}")
    end
  end

  # Seconds for one query, including a retry over TCP when a reply is cut short.
  TIMEOUT = 1.5
  # Seconds for the whole trace.
  TOTAL_TIME = 7
  MAX_QUERIES = 40
  MAX_ADDRESSES = 2

  # Referrals often name a nameserver without its address. Like `dig +trace`,
  # those are found with an ordinary lookup.
  RESOLVERS = %w[1.1.1.1 8.8.8.8].freeze

  def initialize
    @deadline = Time.monotonic_now + TOTAL_TIME
    @queries = 0
    @mutex = Mutex.new
  end

  # The address is checked here, right before it is used, and is never a name
  # that could resolve to something else.
  def ask(address, name, type, recurse: false)
    raise Failure, :no_address unless address
    raise Failure, :not_public unless PublicAddress.allowed?(address)

    time = reserve_query
    checked(
      begin
        resolver(address, [time, TIMEOUT].min, recurse).
          send_message(message(name, type, recurse))
      rescue Dnsruby::NXDomain => e
        e.response
      end
    )
  rescue Dnsruby::ResolvTimeout
    raise DNSTrace::Stopped, :out_of_time if time < TIMEOUT

    raise Failure, :timeout
  rescue Dnsruby::ServFail, Dnsruby::Refused, Dnsruby::NotImp => e
    raise Failure, e.class.name.demodulize.downcase.to_sym
  rescue Dnsruby::ResolvError
    raise Failure, :error
  rescue IOError, SystemCallError
    raise Failure, :unreachable
  end

  def resolve(name, type)
    RESOLVERS.each do |resolver|
      response = ask(resolver, name, type, recurse: true)
      return DNSTrace::Zone.addresses(response.answer, type).first(MAX_ADDRESSES)
    rescue Failure => e
      return [] unless %i[timeout unreachable].include?(e.reason)
    end
    []
  end

  private

  # Returns the seconds left. Nameservers are compared from several threads.
  def reserve_query
    time = @deadline - Time.monotonic_now
    raise DNSTrace::Stopped, :out_of_time unless time.positive?

    @mutex.synchronize do
      raise DNSTrace::Stopped, :too_many_steps if @queries >= MAX_QUERIES

      @queries += 1
    end
    time
  end

  # Records outside the internet class have no fields to read, and no real
  # nameserver mixes them in.
  def checked(response)
    records = response.answer.to_a + response.authority.to_a
    raise Failure, :error if records.any? { |record| record.klass != 'IN' }

    response
  end

  def resolver(address, timeout, recurse)
    Dnsruby::Resolver.new(
      nameserver: address, port: 53, do_caching: false, recurse: recurse,
      packet_timeout: timeout, query_timeout: timeout
    )
  end

  def message(name, type, recurse)
    Dnsruby::Message.new(name, type).tap do |message|
      message.header.rd = recurse
      message.do_caching = false
      message.do_validation = false
    end
  end
end
