module ApplicationHelper
  def page_title
    [ content_for(:title), "Hostvitals" ].compact_blank.join(" · ")
  end
end
