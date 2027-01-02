# Answers lookups as JSON or plain text for clients that want data instead of a
# page. Include it after LimitsLookups and RunsTraces, whose
# messages it replaces for them.
module RendersAnswers
  extend ActiveSupport::Concern

  included do
    # One URL has several formats, so a cache could mix them up.
    prepend_before_action :no_store
  end

  private

  def api_request?
    !lookup_format.html?
  end

  def lookup_format
    @lookup_format ||= LookupFormat.new(request)
  end

  def render_answer(answer)
    if lookup_format.json?
      render_api_json(answer.as_json)
    else
      render "#{answer.is_a?(QueryGroup) ? answer.model_name.plural : 'application'}/answer",
             formats: :text, layout: false, locals: { answer: answer }
    end
  end

  def render_api_error(message, status:)
    if lookup_format.json?
      render_api_json({ error: message }, status: status)
    else
      render plain: "Error: #{message}\n", status: status
    end
  end

  # Any site can read the JSON. Cookies are never needed, so they aren't allowed.
  def render_api_json(content, status: :ok)
    response.headers['Access-Control-Allow-Origin'] = '*'
    response.headers['Access-Control-Expose-Headers'] = 'Retry-After'
    render json: "#{JSON.pretty_generate(content)}\n", status: status
  end

  def render_too_many_lookups
    return super unless api_request?

    render_api_error(
      "You can run #{LimitsLookups::LIMIT} lookups a minute, and looking up " \
      'several at once counts each one. An authoritative lookup counts as ' \
      "#{Search::TRACE_COST}. Wait a minute, then try again.", status: :too_many_requests
    )
  end

  def render_trace_busy
    return super unless api_request?

    render_api_error(
      I18n.t('queries.trace.busy'), status: :service_unavailable
    )
  end
end
