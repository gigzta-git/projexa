# frozen_string_literal: true

module Reporting
  # The outputs a graph can offer. Adding one means adding an entry here (and a
  # renderer / client action for its format), then listing it in a chart's
  # `outputs`.
  module OutputRegistry
    Output = Struct.new(:key, :label, :mime_type, :server, :renderer, :client_action, keyword_init: true) do
      def server? = server
      def client? = !server
    end

    ALL = {
      pdf: Output.new(
        key: :pdf,
        label: "Download PDF",
        mime_type: "application/pdf",
        server: true,
        renderer: ->(chart) { Reporting::PdfChartReport.new(chart).render }
      ),
      png: Output.new(
        key: :png,
        label: "Download PNG",
        mime_type: "image/png",
        server: false,
        client_action: "download"
      )
    }.freeze

    module_function

    def fetch(key)
      ALL[key.to_s.to_sym]
    end

    def for(chart)
      chart.output_formats.filter_map { |key| fetch(key) }
    end
  end
end
