class RedirectController < ApplicationController
  include LimitsLookups
  include RefusesPrefetch

  def create
    query = Query.new(params.permit(:server, :type, :domain_name))
    query.server ||= 'Cloudflare'
    query.session_id = ensure_session_id

    if query.valid?
      query.do_dns_lookup!
      query.save

      redirect_to query_path(query)
    else
      not_found
    end
  end
end
