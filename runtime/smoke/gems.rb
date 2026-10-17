# Smoke test for gems with a C extension and C libraries of their own
# (see run.rb, OCRAN_SMOKE_GEMS=1): nokogiri and sqlite3, built from source
# against the runtime's SDK (libxml2, libxslt, SQLite) and linked into the
# executable.
require "nokogiri"
require "sqlite3"

doc = Nokogiri::XML("<a><b>1</b><b>2</b></a>")
puts "html=#{Nokogiri::HTML("<p class='x'>héllo</p>").at_css("p.x").text}"
puts "xpath=#{doc.xpath("//b").map(&:text).join(",")}"
xslt = Nokogiri::XSLT(<<~XSL)
  <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
    <xsl:output method="text"/>
    <xsl:template match="/">sum=<xsl:value-of select="sum(//b)"/></xsl:template>
  </xsl:stylesheet>
XSL
puts "xslt=#{xslt.apply_to(doc)}"
db = SQLite3::Database.new(":memory:")
db.execute("create virtual table t using fts5(body)")
db.execute("insert into t values ('static sqlite')")
puts "sqlite=#{db.get_first_value("select body from t where t match 'sqlite'")}"
exe = ENV["OCRAN_EXECUTABLE"]
from_disk = exe ? $LOADED_FEATURES.select { File.absolute_path?(_1) && !_1.start_with?(exe.tr("\\", "/")) } : []
puts "from_disk=#{from_disk.size}"
