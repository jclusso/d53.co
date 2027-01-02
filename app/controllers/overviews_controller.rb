class OverviewsController < ApplicationController
  include LimitsLookups

  self.lookups_per_request = Overview::TYPES.size

  def show
    @overview = Overview.includes(:queries).find(params[:id])
    @query = Query.new(@overview.slice(:domain, :server))
  end

  def create
    @query = Query.new(params.require(:query).permit(:domain, :type, :server))
    @query.type ||= 'A'
    @query.session_id = ensure_session_id

    if @query.valid?
      redirect_to Overview.look_up!(@query)
    else
      render 'queries/index', status: :unprocessable_entity
    end
  end

  def destroy
    Overview.for_session(session.id.to_s).find(params[:id]).destroy!

    redirect_to root_path
  end
end
