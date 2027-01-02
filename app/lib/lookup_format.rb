# The format to answer a lookup in: `:json`, `:text`, or `:html` for the page
# browsers get.
#
# A `.json` at the end of the path isn't enough to choose JSON, because links
# with one have always opened the page in browsers.
class LookupFormat
  FORMATS = %i[html json text].freeze
  # These accept anything by default but can't show a page.
  COMMAND_LINE_CLIENTS = %r{\A(?:curl|wget|httpie|xh)/|\bpowershell/}i

  def initialize(request)
    @request = request
  end

  def to_sym
    requested || accepted || command_line_default || :html
  end

  def html? = to_sym == :html
  def json? = to_sym == :json

  private

  def requested
    known(@request.query_parameters['format'])
  end

  # Browsers list HTML before anything else they accept.
  def accepted
    types = Mime::Type.parse(@request.accept.to_s)
    types.map(&:to_sym).find { |type| FORMATS.include?(type) }
  rescue Mime::Type::InvalidMimeType
    nil
  end

  def command_line_default
    return unless @request.user_agent.to_s.match?(COMMAND_LINE_CLIENTS)

    known(@request.path_parameters[:format]) || :text
  end

  def known(name)
    FORMATS.find { |format| format.to_s == name }
  end
end
