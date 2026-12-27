# For pages about one server and one period, which the reader picks in the row at the top.
module ShowsHistory
  extend ActiveSupport::Concern

  private

  # periods: names of History::PERIODS. The first one is used unless the reader picks another.
  def find_history(periods)
    @servers = current_account.servers.order(:name, :id)
    @server = params[:server].present? ? @servers.find(params[:server].to_s) : @servers.first
    @periods = History::PERIODS.select { |period| periods.include?(period.name) }
    period = @periods.find { |choice| choice.name == params[:period] } || @periods.find { |choice| choice.name == periods.first }
    @history = History.new(@server, period) if @server
  end
end
