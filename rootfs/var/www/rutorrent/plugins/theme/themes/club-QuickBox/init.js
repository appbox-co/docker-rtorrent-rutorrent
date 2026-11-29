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

/* ruTorrent tags theme CSS with its own version (?v=5315 on every 5.3.15.x
 * image), so browsers keep a cached plugins.css across image updates. The
 * theme plugin requests plugins.css after this file runs, so give it a URL of
 * its own and change the value whenever plugins.css changes. style.css and
 * stable.css are requested before this file runs and keep their URLs. */
plugin.loadCSS = function(name, onLoadFunc)
{
	injectCSS(this.path + name + ".css?appbox=5.3.15.15", onLoadFunc);
	return(this);
};

plugin.oldTableCreate = dxSTable.prototype.create;
dxSTable.prototype.create = function(ele, styles, aName)
{
	plugin.oldTableCreate.call(this, ele, styles, aName);
	this.prgStartColor = new RGBackground("#96281B");
	this.prgEndColor = new RGBackground("#1E824C");
}
