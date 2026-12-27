-- News: what happens in the galaxy, collected, ranked and told at stations. The text program is
-- `Shared/News`. Design: doc/script/news.md
return {
    Desk = require("Modules.News.Managers.NewsDesk"),
    Facts = require("Modules.News.Managers.NewsFacts"),
    System = require("Modules.News.Systems.NewsSystem"),
}
