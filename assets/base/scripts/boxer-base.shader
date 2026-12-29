// What the program draws without a map. No smaller copies: the text must stay sharp.
gfx/2d/bigchars
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/bigchars.tga
		blendFunc blend
		rgbGen vertex
		alphaGen vertex
	}
}

console
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/console.tga
		blendFunc blend
	}
}

white
{
	{
		map *white
		blendFunc blend
		rgbGen vertex
		alphaGen vertex
	}
}

// For shapes in the world made of coloured faces. The menu's white knows no depth: they would show through walls.
solid
{
	cull none
	{
		map *white
		rgbGen vertex
	}
}

glow
{
	cull none
	{
		map *white
		blendFunc add
		rgbGen vertex
	}
}

menu/background
{
	nopicmip
	nomipmaps
	{
		map menu/background.tga
	}
}

menu/cursor
{
	nopicmip
	nomipmaps
	{
		map menu/cursor.tga
		blendFunc blend
		rgbGen vertex
		alphaGen vertex
	}
}

gfx/blast
{
    cull none
    {
        map gfx/blast.tga
        blendFunc add
        rgbGen vertex
    }
}
