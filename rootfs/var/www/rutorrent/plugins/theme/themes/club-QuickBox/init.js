/*
 *  club-QuickBox skin for ruTorrent
 */

plugin.QuickBoxAllDone = plugin.allDone;
plugin.allDone = function()
{
	plugin.QuickBoxAllDone.call(this);
	$.each(["diskapceh","diskspace","quotaspace","cpuload"], function(ndx,name)
	{
		var plg = thePlugins.get(name);
		if(plg && plg.enabled)
		{
			plg.prgStartColor = new RGBackground("#1E824C");
			plg.prgEndColor = new RGBackground("#96281B");
		}
	});
}

/* ruTorrent tags its CSS with its own version (?v=5315 on every 5.3.15.x
 * image), so browsers keep cached copies across image updates. 5.3.15.15
 * changed ruTorrent's css/stable.css and this theme's plugins.css, so both
 * get URLs of their own; change the value whenever either file changes.
 * index.html has already loaded css/stable.css when this file runs, so its
 * link is pointed at the new URL in place. The theme plugin requests
 * plugins.css after this file runs. This theme's style.css and stable.css
 * keep their URLs. */
plugin.QuickBoxCSSKey = "appbox=5.3.15.15";
$('link[href^="./css/stable.css"]').attr("href", "./css/stable.css?" + plugin.QuickBoxCSSKey + "&v=5315");
plugin.loadCSS = function(name, onLoadFunc)
{
	injectCSS(this.path + name + ".css?" + plugin.QuickBoxCSSKey, onLoadFunc);
	return(this);
};

plugin.oldTableCreate = dxSTable.prototype.create;
dxSTable.prototype.create = function(ele, styles, aName)
{
	plugin.oldTableCreate.call(this, ele, styles, aName);
	this.prgStartColor = new RGBackground("#96281B");
	this.prgEndColor = new RGBackground("#1E824C");
}
