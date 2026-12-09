
var iframes = document.getElementsByTagName('iframe');
for(var i = 0 ; i < iframes.length ; i ++ )
{
    var d = iframes[i];
    d.style.width = "100%";
    d.style.height = "auto";
}

var images = new Array;
var exclude = [
               'https://www.zhihu.com/equation',
               'http://www.zhihu.com/equation'
               ];

function endWith(str,endStr){
    var d=str.length-endStr.length;
    return (d>=0&&str.lastIndexOf(endStr)==d);
}

var links = document.getElementsByTagName('a');
for(var i = 0 ; i < links.length ; i ++ )
{
    var link = links[i];
    var noProxy = link.href.indexOf("file://");
    if(noProxy == 0 && !(window.PageswellRenderArticle && (link.getAttribute("href") || "").startsWith("#")))
    {
        link.href = "http:" + link.href.toString().substr(7);
    }
    if (link.parentNode.nodeName == "U")
    {
        link.parentNode.classList.add("noUnderLine");
    }
}

var underLines = document.getElementsByTagName('u');
for(var i = 0 ; i < underLines.length ; i ++ )
{
    var under = underLines[i];
    if (under.parentNode.nodeName == "A")
    {
        under.classList.add("noUnderLine");
    }
}


document.querySelectorAll("#markdown-body table").forEach(function(table) {
    var container = document.createElement("div");
    container.className = "reader-table-scroll";
    table.parentNode.insertBefore(container, table);
    container.appendChild(table);
});

var imgs = document.getElementsByTagName('img');
for(var i = 0 ; i < imgs.length ; i ++ )
{
    var img = imgs[i];
    if (!img.getAttribute("src")) {
        var source = img.dataset.original || img.dataset.src;
        if (!source) continue;
        img.src = source;
    }
    
    var noHost = img.src.indexOf("file://");
    if(noHost == 0)
    {
        img.src = host + img.src.toString().substr(7);
    }
    
    if (img.parentNode.nodeName == "A")
    {
        img.parentNode.classList.add("aimg");
    }
    
    const imageIndex = images.push(img.getAttribute("src")) - 1;
    if (img.parentNode.nodeName != "A") {
        img.onclick = function(event) {
            if (!event.isTrusted) return;
            alert("openimage:" + imageIndex);
        };
    }
    
    var fdStart = img.src.indexOf("http");
    
    if(fdStart == 0) {
        var change = true;
        for(var j in exclude)
        {
            console.log(img.src.indexOf(exclude[j]),img.src);
            change = change && img.src.indexOf(exclude[j]) != 0;
        }
        if(endWith(img.src,"gif"))
        {
            change = false;
        }
        if(change){
//            img.src = "inner" + img.src;
        }
    }
    else {
        
    }
}

function removeInlineCss(name)
{
    var spans = document.getElementsByTagName(name);
    for(var i in spans)
    {
        if (typeof spans[i].style != "undefined") {
            spans[i].style.cssText = "";
        }
    }
}
removeInlineCss("span");
removeInlineCss("p");
removeInlineCss("div");
removeInlineCss("a");
removeInlineCss("img");

function setFont(e)
{
    document.getElementsByTagName('body')[0].style.setProperty('font-family',e,'important');
    document.getElementsByTagName('html')[0].style.setProperty('font-family',e,'important');
}

function setFontSize(e)
{
    document.getElementsByTagName('body')[0].style.setProperty('font-size',e+"px","important");
    document.getElementsByTagName('html')[0].style.setProperty('font-size',e+"px","important");
}

function setLineHeight(e)
{
    document.getElementsByTagName('body')[0].style.setProperty('line-height',e+"rem","important");
    document.getElementsByTagName('html')[0].style.setProperty('line-height',e+"rem","important");
}

function setAlign(e)
{
    document.getElementsByTagName('body')[0].style.setProperty('text-align',e,"important");
    document.getElementsByTagName('html')[0].style.setProperty('text-align',e,"important");
}

// Article typography is already in the document head. Bundled help pages still
// use the legacy settings bridge.
if (!document.getElementById('pageswell-article-typography')) {
    setFontSize(window.prompt('getFontSize', '20'));
    setLineHeight(window.prompt('getLineHeight', '1.6'));
    setAlign(window.prompt('getAlign', 'justify'));
    setFont(window.prompt('getFont', '-apple-system,sans-serif'));
}
