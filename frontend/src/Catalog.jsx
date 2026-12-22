import { useState } from 'react'
import {
  ArrowRight,
  ArrowUpDown,
  ChevronRight,
  ChevronLeft,
  Heart,
  Star,
  Truck,
  ShieldCheck,
} from 'lucide-react'
import { useMarket, useLoad, money, date, Empty, Loading, Photo, Buy } from './shared'

const campaigns = [
  {
    file: '101',
    title: 'Звук без границ',
    subtitle: 'Беспроводные наушники Apple AirPods Max',
    style: 'sound',
  },
  { file: '90_4', title: 'В ритме города', subtitle: 'Кроссовки Puma Future Rider', style: 'sneakers' },
  { file: '10', title: 'Цветочные ноты', subtitle: 'Парфюмерная вода Gucci Bloom', style: 'bloom' },
]

function Banner({ products }) {
  const [index, setIndex] = useState(0)
  const slides = campaigns
    .map((c) => ({
      ...c,
      product: products.find(
        (p) => p.attributes?.image_url === '/images/' + c.file + '.webp' && p.quantity > 0,
      ),
    }))
    .filter((c) => c.product)
  if (!slides.length) return null
  const current = index % slides.length
  const slide = slides[current]
  const move = (delta) => setIndex((current + delta + slides.length) % slides.length)
  return (
    <section className={'banner ' + slide.style} aria-label="Подборка товаров">
      <div className="rings">
        <i />
        <i />
        <i />
        <i />
      </div>
      <div className="heroCopy">
        <h1>{slide.title}</h1>
        <p>{slide.subtitle}</p>
        <a className="heroCta" href={'#/product/' + slide.product.id}>
          Смотреть товар <ArrowRight size={19} />
        </a>
      </div>
      <a className="heroImage" href={'#/product/' + slide.product.id}>
        <Photo product={slide.product} />
      </a>
      {slides.length > 1 && (
        <>
          <div className="dots">
            {slides.map((c, i) => (
              <button
                key={c.file}
                aria-label={c.title}
                onClick={() => setIndex(i)}
                className={current === i ? 'selected' : ''}
              />
            ))}
          </div>
          <div className="arrows">
            <button aria-label="Предыдущий баннер" onClick={() => move(-1)}>
              <ChevronLeft size={19} />
            </button>
            <button aria-label="Следующий баннер" onClick={() => move(1)}>
              <ChevronRight size={19} />
            </button>
          </div>
        </>
      )}
    </section>
  )
}

function Favorite({ product }) {
  const { favorites, toggleFavorite } = useMarket()
  const active = favorites.includes(product.id)
  return (
    <button
      aria-pressed={active}
      aria-label={active ? 'Убрать из избранного' : 'В избранное'}
      className={'favorite ' + (active ? 'liked' : '')}
      onClick={() => toggleFavorite(product.id)}
    >
      <Heart size={21} fill={active ? 'currentColor' : 'none'} />
    </button>
  )
}
function Price({ product }) {
  const old = Number(product.attributes?.old_price)
  return (
    <div className="price">
      <strong>{money(product.price)}</strong>
      {old > product.price && <s>{money(old)}</s>}
    </div>
  )
}
function Card({ product }) {
  const link = '#/product/' + product.id
  const old = Number(product.attributes?.old_price)
  return (
    <article className="card">
      <div className="picture">
        <a href={link}>
          <Photo product={product} />
        </a>
        {old > product.price && (
          <span className="discount">−{Math.round((1 - product.price / old) * 100)}%</span>
        )}
        <Favorite product={product} />
      </div>
      <Price product={product} />
      <a className="productTitle" href={link}>
        {product.title}
      </a>
      <div className="cardStore">
        {product.rating && (
          <span className="rating">
            <Star size={15} fill="currentColor" />
            {product.rating}
          </span>
        )}
        {product.store_name}
      </div>
      <Buy product={product} compact />
    </article>
  )
}
export function Catalog({ page, param }) {
  const { categories, favorites } = useMarket()
  const [sort, setSort] = useState('new')
  const [count, setCount] = useState(15)
  const home = page === ''
  const search = page === 'search'
  const saved = page === 'favorites'
  const category = categories.find((c) => c.id === Number(param))
  const url =
    '/products' +
    (search
      ? '?q=' + encodeURIComponent(param)
      : page === 'category'
        ? '?category_id=' + Number(param)
        : '')
  const resource = useLoad(url, { many: true })
  if (!resource.data) return <Loading resource={resource} />
  let products = resource.data.filter((p) => !saved || favorites.includes(p.id))
  if (sort === 'low') products.sort((a, b) => a.price - b.price)
  if (sort === 'high') products.sort((a, b) => b.price - a.price)
  if (sort === 'rating') products.sort((a, b) => (b.rating || 0) - (a.rating || 0))
  const title = search
    ? 'Поиск «' + param + '»'
    : saved
      ? 'Избранное'
      : category?.name || 'Товары для вас'
  return (
    <>
      {home && <Banner products={resource.data} />}
      <div className="catalogTop">
        <h2>{title}</h2>
        {products.length > 0 && (
          <label className="sort">
            <ArrowUpDown size={16} />
            <select aria-label="Сортировка" value={sort} onChange={(e) => setSort(e.target.value)}>
              <option value="new">Сначала новые</option>
              <option value="low">Сначала дешевле</option>
              <option value="high">Сначала дороже</option>
              <option value="rating">По рейтингу</option>
            </select>
          </label>
        )}
      </div>
      {products.length === 0 ? (
        <Empty
          title={
            saved
              ? 'Здесь появятся избранные товары'
              : home
                ? 'В каталоге пока нет товаров'
                : 'Товары не найдены'
          }
        >
          {home ? (
            <a href="#/seller" className="primary">
              Открыть магазин
            </a>
          ) : null}
        </Empty>
      ) : (
        <div className="grid">
          {products.slice(0, count).map((product) => (
            <Card key={product.id} product={product} />
          ))}
        </div>
      )}
      {count < products.length && (
        <button className="soft more" onClick={() => setCount((n) => n + 15)}>
          Показать ещё
        </button>
      )}
    </>
  )
}

export function Product({ id }) {
  const resource = useLoad('/products/' + id)
  const reviews = useLoad('/products/' + id + '/reviews', { many: true })
  const product = resource.data
  if (!product) return <Loading resource={resource} />
  return (
    <>
      <div className="crumbs">
        <a href="#/">Каталог</a>
        <ChevronRight size={15} />
        <a href={'#/category/' + product.category_id}>{product.category_name}</a>
      </div>
      <div className="detail">
        <div className="picture">
          <Photo product={product} />
          <Favorite product={product} />
        </div>
        <section className="detailText">
          <span className="muted">{product.store_name}</span>
          <h1>{product.title}</h1>
          {product.rating && (
            <span className="rating">
              <Star size={17} fill="currentColor" />
              {product.rating}
            </span>
          )}
          <p>{product.description}</p>
          {Object.entries(product.attributes)
            .filter(([k, v]) => !['old_price', 'image_url'].includes(k) && typeof v !== 'object')
            .map(([k, v]) => (
              <p className="spec" key={k}>
                {k}
                <b>{String(v)}</b>
              </p>
            ))}
          <Price product={product} />
          <span className={product.quantity ? 'green' : 'muted'}>
            {product.quantity ? 'В наличии · ' + product.quantity + ' шт.' : 'Нет в наличии'}
          </span>
          <Buy product={product} />
          <p className="feature">
            <Truck size={19} /> Выбор адреса доставки в корзине
          </p>
          <p className="feature">
            <ShieldCheck size={19} /> Оплата при получении
          </p>
        </section>
      </div>
      <h2 className="sectionTitle">Отзывы</h2>
      {!reviews.data ? (
        <Loading resource={reviews} />
      ) : reviews.data.length ? (
        reviews.data.map((r) => (
          <article className="panel review" key={r.id}>
            <span className="rating">★ {r.score}</span> · {date(r.created_at)}
            <p>{r.comment}</p>
          </article>
        ))
      ) : (
        <p className="muted">Пока нет отзывов. Оценить товар можно после получения заказа.</p>
      )}
    </>
  )
}
